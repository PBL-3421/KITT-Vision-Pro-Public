#if targetEnvironment(simulator)
import Foundation

/// Explicit local development path. No listener or speech credentials are exposed over the network.
@MainActor final class SimulatorSpeechBridge {
    private let directory: URL
    private var session: UUID?
    private var monitor: Task<Void, Never>?
    var onEvent: ((SpeechBridgeEvent) -> Void)?
    var onError: ((String) -> Void)?

    init(directory: URL) { self.directory = directory }

    func start() throws {
        guard let ready = try? Data(contentsOf: directory.appendingPathComponent("ready.json")),
              let heartbeat = try? JSONDecoder().decode(Date.self, from: ready),
              abs(heartbeat.timeIntervalSinceNow) < 4 else {
            throw ConnectionFailure("Open KITT Microphone on this Mac before starting a simulator voice turn.")
        }
        let id = UUID()
        session = id
        try write("lease", file: "lease.json", session: id)
        try write("start", file: "command.json", session: id)
        let started = Date()
        monitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.session == id else { return }
                do {
                    try self.write("lease", file: "lease.json", session: id)
                    if let data = try? Data(contentsOf: self.directory.appendingPathComponent("event.json")),
                       let event = try? JSONDecoder().decode(SpeechBridgeEvent.self, from: data),
                       event.session == id, abs(event.timestamp.timeIntervalSinceNow) < 5 {
                        self.onEvent?(event)
                    }
                    guard self.session == id else { return }
                    let ready = try Data(contentsOf: self.directory.appendingPathComponent("ready.json"))
                    let heartbeat = try JSONDecoder().decode(Date.self, from: ready)
                    guard abs(heartbeat.timeIntervalSinceNow) < 5 else {
                        throw ConnectionFailure("The Mac microphone companion stopped responding.")
                    }
                    if Date().timeIntervalSince(started) > 75 {
                        throw ConnectionFailure("The simulator voice turn timed out.")
                    }
                    try await Task.sleep(for: .milliseconds(120))
                } catch is CancellationError { return }
                catch { self.onError?(error.localizedDescription); return }
            }
        }
    }
    func finish() {
        guard let session else { return }
        do { try write("finish", file: "command.json", session: session) }
        catch { onError?(error.localizedDescription) }
    }
    func cancel() {
        monitor?.cancel(); monitor = nil
        if let session { try? write("cancel", file: "command.json", session: session) }
        session = nil
    }
    private func write(_ action: String, file: String, session: UUID) throws {
        let command = SpeechBridgeCommand(id: UUID(), session: session, action: action, timestamp: Date())
        try JSONEncoder().encode(command).write(to: directory.appendingPathComponent(file), options: .atomic)
    }
}
#endif
