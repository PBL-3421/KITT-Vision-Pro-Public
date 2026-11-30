import AVFoundation
import Speech
import Observation

/// Captures one spoken turn. Reply transport is supplied by the shared KITT infrastructure.
@MainActor @Observable
final class VoiceSession {
    enum State { case idle, authorizing, listening, finishing }
    var state: State = .idle
    var transcript = ""
    var level = 0.0
    var status = "Ready to listen"
    var errorMessage: String?
    var onTurn: ((String) -> Void)?
    private let engine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var generation = UUID()
    private var silence: Task<Void, Never>?
    private var lastWords = ""
    private var deadline: Task<Void, Never>?
    #if targetEnvironment(simulator)
    private var bridge: SimulatorSpeechBridge?
    #endif

    func start() async {
        guard state == .idle else { return }
        let token = UUID()
        generation = token
        state = .authorizing
        errorMessage = nil
        transcript = ""
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--speech-bridge-directory"), args.indices.contains(index + 1) {
            let companion = SimulatorSpeechBridge(directory: URL(fileURLWithPath: args[index + 1], isDirectory: true))
            companion.onEvent = { [weak self] event in
                guard let self, self.generation == token else { return }
                self.transcript = event.text
                self.level = event.level
                switch event.phase {
                case "listening": self.state = .listening; self.status = "Listening through this Mac…"
                case "finishing": self.state = .finishing; self.status = "Finishing your words…"
                case "final": self.complete()
                case "error": self.fail(event.error ?? "The Mac microphone stopped.")
                case "idle":
                    if self.state != .authorizing { self.cancel(); self.status = "No words heard. Try again." }
                default: break
                }
            }
            companion.onError = { [weak self] message in
                guard let self, self.generation == token else { return }
                self.fail(message)
            }
            bridge = companion
            do { try companion.start() } catch { fail(error.localizedDescription) }
            return
        }
        #endif
        #if os(macOS)
        let microphone = await AVCaptureDevice.requestAccess(for: .audio)
        #else
        let microphone = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
        #endif
        guard generation == token else { return }
        guard microphone else { fail("Allow microphone access in Settings to talk to KITT."); return }
        let authorization = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard generation == token else { return }
        guard authorization == .authorized else {
            fail("Allow speech recognition in Settings to show your spoken words."); return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            fail("Speech recognition is unavailable. Please try again shortly."); return
        }
        do {
            speechRecognizer = recognizer
            #if !os(macOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true)
            #endif
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                fail("No microphone input is available."); return
            }
            let capture = SFSpeechAudioBufferRecognitionRequest()
            capture.shouldReportPartialResults = true
            capture.taskHint = .dictation
            request = capture
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                capture.append(buffer)
                guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
                var sum: Float = 0
                for index in 0..<Int(buffer.frameLength) { sum += channel[index] * channel[index] }
                let value = min(1, Double(sqrt(sum / Float(buffer.frameLength))) * 6)
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.level = value
                }
            }
            tapInstalled = true
            recognition = recognizer.recognitionTask(with: capture) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal == true
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    if let text {
                        self.transcript = text
                        if text != self.lastWords, self.state == .listening {
                            self.lastWords = text
                            self.silence?.cancel()
                            self.silence = Task { @MainActor [weak self] in
                                try? await Task.sleep(for: .seconds(2.6))
                                guard !Task.isCancelled, let self, self.generation == token else { return }
                                self.finish()
                            }
                        }
                    }
                    if final { self.complete() }
                    else if let error {
                        if self.state == .finishing, !self.transcript.isEmpty { self.complete() }
                        else {
                            #if targetEnvironment(simulator)
                            if (error as NSError).domain == "kLSRErrorDomain", (error as NSError).code == 300 {
                                self.fail("This simulator cannot load Apple’s speech model. Use the KITT Mac microphone companion for laptop testing.")
                            } else { self.fail("Speech recognition stopped: \(error.localizedDescription)") }
                            #else
                            self.fail("Speech recognition stopped: \(error.localizedDescription)")
                            #endif
                        }
                    }
                }
            }
            engine.prepare()
            try engine.start()
            state = .listening
            status = "Listening… Tap Done when finished"
            deadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(55))
                guard !Task.isCancelled, let self, self.generation == token else { return }
                self.finish()
            }
        } catch { fail("Unable to start the microphone: \(error.localizedDescription)") }
    }

    func finish() {
        guard state == .listening else { return }
        #if targetEnvironment(simulator)
        if let bridge {
            state = .finishing
            status = "Finishing your words…"
            bridge.finish()
            return
        }
        #endif
        silence?.cancel()
        stopCapture()
        state = .finishing
        status = "Finishing your words…"
        request?.endAudio()
        deadline?.cancel()
        let token = generation
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.complete()
        }
    }

    func cancel() {
        generation = UUID()
        #if targetEnvironment(simulator)
        bridge?.cancel(); bridge = nil
        #endif
        deadline?.cancel()
        silence?.cancel()
        lastWords = ""
        level = 0
        stopCapture()
        recognition?.cancel()
        recognition = nil
        speechRecognizer = nil
        request = nil
        transcript = ""
        state = .idle
        status = "Ready to listen"
    }

    private func complete() {
        let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        cancel()
        if words.isEmpty { status = "No words heard. Try again." }
        else { status = "Words captured"; onTurn?(words) }
    }

    private func fail(_ message: String) {
        cancel()
        errorMessage = message
        status = "Voice unavailable"
    }

    private func stopCapture() {
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
    }
}
