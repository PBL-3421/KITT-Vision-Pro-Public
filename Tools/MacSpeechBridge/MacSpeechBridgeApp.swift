import SwiftUI
import AppKit
import Observation

@main struct MacSpeechBridgeApp: App {
    @State private var bridge = MacBridge()
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 18) {
                Image(systemName: "mic.circle.fill").font(.system(size: 52)).foregroundStyle(.red)
                Text("KITT Microphone").font(.title2.bold())
                Text("Voice input for the Vision Pro simulator").foregroundStyle(.secondary)
                Text(bridge.status).multilineTextAlignment(.center)
                ProgressView(value: bridge.voice.level).tint(.red)
                if let error = bridge.voice.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
                Text("Use “Talk to KITT” in the simulator.\nThe microphone stays off until you start a turn.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Stop microphone") { bridge.stop() }
            }
            .padding(28).frame(width: 400)
            .task { await bridge.run() }
            .onDisappear { bridge.stop() }
        }
        .windowResizability(.contentSize)
    }
}

@MainActor @Observable final class MacBridge {
    let voice = VoiceSession()
    var status = "Preparing local speech connection…"
    private var directory: URL?
    private var active: UUID?
    private var lastCommand: UUID?
    private var completed = false
    private var startup: Task<Void, Never>?

    init() {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--bridge-directory"), args.indices.contains(index + 1) {
            directory = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        } else if let path = try? String(contentsOfFile: "/private/tmp/kitt-active-speech-bridge.path", encoding: .utf8),
                  path.hasPrefix("/private/tmp/kitt-speech-bridge."), !path.contains("..") {
            directory = URL(fileURLWithPath: path, isDirectory: true)
        }
        voice.onTurn = { [weak self] words in
            guard let self, let active = self.active else { return }
            self.completed = true
            self.publish(session: active, phase: "final", text: words)
            self.status = "Words delivered to KITT"
        }
    }

    func run() async {
        guard let directory, FileManager.default.fileExists(atPath: directory.path) else {
            status = "Launch with the simulator speech setup script."; return
        }
        status = "Ready · microphone off"
        defer { stop(); try? FileManager.default.removeItem(at: directory.appendingPathComponent("ready.json")) }
        while !Task.isCancelled {
            try? JSONEncoder().encode(Date()).write(to: directory.appendingPathComponent("ready.json"), options: .atomic)
            if let data = try? Data(contentsOf: directory.appendingPathComponent("command.json")),
               let command = try? JSONDecoder().decode(SpeechBridgeCommand.self, from: data),
               command.id != lastCommand, abs(command.timestamp.timeIntervalSinceNow) < 6 {
                lastCommand = command.id
                switch command.action {
                case "start":
                    startup?.cancel()
                    voice.cancel()
                    active = command.session
                    completed = false
                    status = "Requesting microphone and speech access…"
                    startup = Task { await voice.start() }
                case "finish": if command.session == active { voice.finish() }
                case "cancel": if command.session == active { stop() }
                default: break
                }
            }
            if let active {
                let lease = (try? Data(contentsOf: directory.appendingPathComponent("lease.json")))
                    .flatMap { try? JSONDecoder().decode(SpeechBridgeCommand.self, from: $0) }
                if lease?.session != active || abs(lease?.timestamp.timeIntervalSinceNow ?? 100) > 5 {
                    stop()
                    status = "Simulator stopped listening · microphone off"
                } else if !completed {
                    let phase: String
                    if voice.errorMessage != nil { phase = "error" }
                    else {
                        switch voice.state {
                        case .authorizing: phase = "authorizing"
                        case .listening: phase = "listening"
                        case .finishing: phase = "finishing"
                        case .idle: phase = "idle"
                        }
                    }
                    publish(session: active, phase: phase, text: voice.transcript, error: voice.errorMessage)
                    status = voice.status
                }
            }
            do { try await Task.sleep(for: .milliseconds(120)) } catch { break }
        }
    }

    func stop() {
        if let active { publish(session: active, phase: "error", text: "", error: "Mac microphone stopped.") }
        active = nil
        startup?.cancel(); startup = nil
        voice.cancel()
        status = "Ready · microphone off"
    }

    private func publish(session: UUID, phase: String, text: String, error: String? = nil) {
        guard let directory else { return }
        let event = SpeechBridgeEvent(session: session, phase: phase, text: text,
                                      level: voice.level, timestamp: Date(), error: error)
        try? JSONEncoder().encode(event).write(to: directory.appendingPathComponent("event.json"), options: .atomic)
    }
}
