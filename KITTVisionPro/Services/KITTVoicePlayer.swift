import Foundation
import AVFoundation
import Observation

/// Existing KITT service contract: POST JSON text; response is mono PCM16LE at 24 kHz.
/// The complete streaming endpoint is configured explicitly, rather than inferred from the gateway.
actor KITTVoiceTransport {
    func stream(url: URL, text: String, token: String?, consume: @escaping @Sendable (Data) async throws -> Void) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ConnectionFailure("The KITT voice server rejected synthesis. Your text reply is still available.")
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard contentType.contains("application/octet-stream") || contentType.contains("audio/pcm") || contentType.contains("audio/raw") else {
            throw ConnectionFailure("The voice server did not return raw PCM audio. Check the streaming endpoint.")
        }
        var chunk = Data()
        var count = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            count += 1
            guard count <= 16 * 1024 * 1024 else { throw ConnectionFailure("The spoken reply exceeded the audio limit.") }
            chunk.append(byte)
            if chunk.count == 19200 {
                try await consume(chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        guard count > 0, count % 2 == 0 else { throw ConnectionFailure("The voice server returned incomplete PCM audio.") }
        if !chunk.isEmpty { try await consume(chunk) }
    }
}

@MainActor @Observable
final class KITTVoicePlayer {
    private(set) var isPlaying = false
    private(set) var level = 0.0
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let transport = KITTVoiceTransport()
    private var generation = UUID()
    private var queued = 0
    private var meterInstalled = false

    init() { engine.attach(player) }

    func speak(_ text: String, profile: ConnectionProfile) async throws {
        stop()
        let url = try profile.speech()
        guard profile.sampleRate == 24000 else { throw ConnectionFailure("KITT voice playback currently expects 24 kHz PCM.") }
        let credential = try SecureStore.read("speech:\(url.absoluteString)")
        let bearer = credential.flatMap { String(data: $0, encoding: .utf8) }
        let token = generation
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: profile.sampleRate, channels: 1, interleaved: false) else {
            throw ConnectionFailure("Unable to configure KITT audio.")
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength)
            var sum: Float = 0
            for index in 0..<count { sum += channel[index] * channel[index] }
            let value = min(1, Double(sqrt(sum / Float(count))) * 5)
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.level = value
            }
        }
        meterInstalled = true
        isPlaying = true
        defer { if generation == token { stop() } }
        try engine.start()
        player.play()
        try await transport.stream(url: url, text: text, token: bearer) { [weak self] data in
            guard let self else { throw CancellationError() }
            try await self.enqueue(data, format: format, generation: token)
        }
        while queued > 0 {
            try Task.checkCancellation()
            guard generation == token else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func enqueue(_ data: Data, format: AVAudioFormat, generation token: UUID) async throws {
        while queued >= 6 {
            try Task.checkCancellation()
            guard generation == token else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(20))
        }
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        let frames = data.count / 2
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channel = buffer.floatChannelData?[0] else { throw ConnectionFailure("Unable to buffer KITT audio.") }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { bytes in
            let source = bytes.bindMemory(to: UInt8.self)
            for index in 0..<frames {
                let word = UInt16(source[index*2]) | (UInt16(source[index*2+1]) << 8)
                channel[index] = Float(Int16(bitPattern: word)) / 32768
            }
        }
        queued += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.queued = max(0, self.queued - 1)
            }
        }
    }

    func stop() {
        generation = UUID()
        player.stop()
        engine.stop()
        if meterInstalled { engine.mainMixerNode.removeTap(onBus: 0); meterInstalled = false }
        queued = 0
        level = 0
        isPlaying = false
    }
}
