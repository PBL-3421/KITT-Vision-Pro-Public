import Foundation
import Observation

protocol GatewaySocket: AnyObject {
    var maximumMessageSize: Int { get set }
    func resume()
    func receive() async throws -> URLSessionWebSocketTask.Message
    func send(_ message: URLSessionWebSocketTask.Message) async throws
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
}
extension URLSessionWebSocketTask: GatewaySocket {}

/// Owns a single authenticated socket. Every RPC and chat turn has a bounded lifetime.
@MainActor @Observable
final class OpenClawGateway {
    private(set) var isConnected = false
    private(set) var status = "Not paired"
    private(set) var deviceID = ""
    var onDelta: ((String) -> Void)?
    private var socket: (any GatewaySocket)?
    private var reader: Task<Void, Never>?
    private var connector: Task<Void, Error>?
    private var generation = UUID()
    private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var deadlines: [String: Task<Void, Never>] = [:]
    private var challenge: [String: Any]?
    private var profile: ConnectionProfile?
    private var lastSequence: Int?
    private var activeTurn: ActiveTurn?
    private var earlyEvents: [[String: Any]] = []
    private let makeSocket: (URL) -> any GatewaySocket
    private let loadIdentity: () throws -> GatewayIdentity
    private let readCredential: (String) throws -> Data?
    private let saveCredential: (Data, String) throws -> Void

    init(socketFactory: @escaping (URL) -> any GatewaySocket = { URLSession.shared.webSocketTask(with: $0) },
         identityLoader: @escaping () throws -> GatewayIdentity = GatewayIdentity.load,
         credentialReader: @escaping (String) throws -> Data? = SecureStore.read,
         credentialWriter: @escaping (Data, String) throws -> Void = { try SecureStore.write($0, account: $1) }) {
        makeSocket = socketFactory
        loadIdentity = identityLoader
        readCredential = credentialReader
        saveCredential = credentialWriter
    }

    private struct ActiveTurn {
        let key: String
        var runID: String
        var acknowledged = false
        let continuation: CheckedContinuation<String, Error>
        let deadline: Task<Void, Never>
    }

    func connect(_ profile: ConnectionProfile, setupToken: String? = nil) async throws {
        if isConnected, self.profile == profile { return }
        if let connector { try await connector.value; return }
        disconnect()
        self.profile = profile
        let token = generation
        let task = Task { @MainActor in
            try await self.handshake(profile, generation: token, setupToken: setupToken)
        }
        connector = task
        defer { if generation == token { connector = nil } }
        do { try await task.value }
        catch {
            if generation == token { disconnect(); status = error.localizedDescription }
            throw error
        }
    }

    private func handshake(_ profile: ConnectionProfile, generation token: UUID, setupToken: String?) async throws {
        let url = try profile.gateway()
        let identity = try loadIdentity()
        deviceID = identity.id
        UserDefaults.standard.set(identity.id, forKey: "kitt.deviceFingerprint")
        status = "Connecting…"
        challenge = nil
        let ws = makeSocket(url)
        ws.maximumMessageSize = 2 * 1024 * 1024
        socket = ws
        ws.resume()
        reader = Task { @MainActor [weak self] in
            do {
                while !Task.isCancelled {
                    let message = try await ws.receive()
                    guard let self, self.generation == token else { return }
                    let data: Data
                    switch message {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let bytes): data = bytes
                    @unknown default: continue
                    }
                    guard let frame = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    self.handle(frame)
                }
            } catch {
                guard let self, self.generation == token else { return }
                self.disconnect()
                self.status = "Connection lost. Reconnect to OpenClaw."
            }
        }
        let end = Date().addingTimeInterval(12)
        while challenge == nil {
            try Task.checkCancellation()
            guard generation == token, Date() < end else { throw ConnectionFailure("OpenClaw did not send its connection challenge.") }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let challenge, let nonce = challenge["nonce"] as? String, !nonce.isEmpty,
              let timestamp = challenge["ts"] as? NSNumber, timestamp.doubleValue >= 0,
              timestamp.doubleValue.rounded() == timestamp.doubleValue,
              timestamp.doubleValue < Double(Int64.max) else { throw ConnectionFailure("OpenClaw sent an invalid connection challenge.") }
        let scopes = ["operator.read", "operator.write"]
        let saved = try readCredential("device:\(url.absoluteString)")
        let bootstrap = saved == nil ? try readCredential("bootstrap:\(url.absoluteString)") : nil
        let credential = setupToken ?? String(data: saved ?? bootstrap ?? Data(), encoding: .utf8) ?? ""
        var params: [String: Any] = [
            "minProtocol": 3, "maxProtocol": 4,
            "client": ["id": "gateway-client", "displayName": "KITT Vision Pro", "version": "0.1.0",
                       "platform": "visionos", "deviceFamily": "apple-vision-pro", "mode": "ui"],
            "role": "operator", "scopes": scopes, "caps": [],
            "locale": "en-US", "userAgent": "KITT-Vision-Pro/0.1.0",
            "device": try identity.proof(nonce: nonce, timestamp: timestamp.int64Value, token: credential, scopes: scopes)
        ]
        if !credential.isEmpty {
            params["auth"] = [setupToken == nil ? "token" : "bootstrapToken": credential]
        }
        let hello = try await rpc("connect", params: params)
        guard generation == token, hello["type"] as? String == "hello-ok" else { throw ConnectionFailure("OpenClaw did not accept the connection.") }
        if let auth = hello["auth"] as? [String: Any], let value = auth["deviceToken"] as? String {
            try saveCredential(Data(value.utf8), "device:\(url.absoluteString)")
        } else if setupToken != nil {
            throw ConnectionFailure("OpenClaw did not issue a device credential for this setup code.")
        }
        let granted = (hello["auth"] as? [String: Any])?["scopes"] as? [String] ?? []
        guard Set(scopes).isSubset(of: Set(granted)) || granted.contains("operator.admin") else {
            throw ConnectionFailure("OpenClaw paired this device without chat access. Approve read and write access, then reconnect.")
        }
        isConnected = true
        status = "Connected to OpenClaw"
    }

    func reply(to text: String, sessionKey: String) async throws -> String {
        guard isConnected else { throw ConnectionFailure("Pair with OpenClaw before talking to KITT.") }
        guard activeTurn == nil else { throw ConnectionFailure("KITT is already working on a reply.") }
        let key = UUID().uuidString
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let deadline = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(180))
                    guard !Task.isCancelled, self?.activeTurn?.key == key else { return }
                    self?.endTurn(.failure(ConnectionFailure("KITT’s reply timed out. The message may have reached OpenClaw; it has not been resent.")))
                }
                activeTurn = ActiveTurn(key: key, runID: key, continuation: continuation, deadline: deadline)
                Task { @MainActor [weak self] in
                    guard let self, self.activeTurn?.key == key else { return }
                    do {
                        let ack = try await self.rpc("chat.send", params: ["sessionKey": sessionKey, "message": text, "idempotencyKey": key])
                        guard self.activeTurn?.key == key else { return }
                        self.activeTurn?.runID = ack["runId"] as? String ?? key
                        self.activeTurn?.acknowledged = true
                        let queued = self.earlyEvents
                        self.earlyEvents.removeAll()
                        queued.forEach { self.handleChat($0) }
                    } catch {
                        if self.activeTurn?.key == key { self.endTurn(.failure(error)) }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.activeTurn?.key == key { self?.endTurn(.failure(CancellationError())) }
            }
        }
    }

    func cancelReply() {
        guard let turn = activeTurn, let profile else { return }
        let runID = turn.runID
        endTurn(.failure(CancellationError()))
        Task { _ = try? await rpc("chat.abort", params: ["sessionKey": profile.sessionKey, "runId": runID]) }
    }

    func disconnect() {
        generation = UUID()
        connector?.cancel(); connector = nil
        reader?.cancel(); reader = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        isConnected = false
        status = "Not connected"
        challenge = nil
        lastSequence = nil
        for continuation in pending.values { continuation.resume(throwing: CancellationError()) }
        pending.removeAll()
        deadlines.values.forEach { $0.cancel() }; deadlines.removeAll()
        endTurn(.failure(CancellationError()))
    }

    private func rpc(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        guard let socket else { throw ConnectionFailure("OpenClaw is disconnected.") }
        let id = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: ["type": "req", "id": id, "method": method, "params": params])
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                deadlines[id] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    guard !Task.isCancelled else { return }
                    self?.finishRPC(id, result: .failure(ConnectionFailure("OpenClaw request timed out (\(method)).")))
                }
                Task { @MainActor [weak self] in
                    do { try await socket.send(.data(data)) }
                    catch { self?.finishRPC(id, result: .failure(error)) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishRPC(id, result: .failure(CancellationError())) }
        }
    }

    private func finishRPC(_ id: String, result: Result<[String: Any], Error>) {
        deadlines.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    private func handle(_ frame: [String: Any]) {
        if frame["type"] as? String == "event", let sequence = frame["seq"] as? Int {
            if let lastSequence, sequence > lastSequence + 1, activeTurn != nil {
                disconnect()
                status = "Connection missed reply updates. Reconnect before the next turn."
                return
            }
            lastSequence = sequence
        }
        if frame["type"] as? String == "res", let id = frame["id"] as? String {
            if frame["ok"] as? Bool == true { finishRPC(id, result: .success(frame["payload"] as? [String: Any] ?? [:])) }
            else {
                let error = frame["error"] as? [String: Any] ?? [:]
                let details = error["details"] as? [String: Any] ?? [:]
                let code = details["code"] as? String ?? error["code"] as? String ?? "REQUEST_FAILED"
                let message: String
                if code == "PAIRING_REQUIRED" || code == "NOT_PAIRED" {
                    let request = details["requestId"] as? String ?? ""
                    UserDefaults.standard.set(["requestId": request,
                        "deviceId": details["deviceId"] as? String ?? deviceID,
                        "reason": details["reason"] as? String ?? "unspecified"], forKey: "kitt.pairingStatus")
                    message = "Approve KITT Vision Pro in OpenClaw’s Devices page, then connect again. \(request)"
                } else { message = "OpenClaw rejected the request (\(code)). Check pairing and access settings." }
                finishRPC(id, result: .failure(ConnectionFailure(message)))
            }
        } else if frame["event"] as? String == "connect.challenge" { challenge = frame["payload"] as? [String: Any] }
        else if frame["event"] as? String == "chat", let payload = frame["payload"] as? [String: Any] { handleChat(payload) }
    }

    private func handleChat(_ payload: [String: Any]) {
        guard let turn = activeTurn, payload["sessionKey"] as? String == profile?.sessionKey else { return }
        guard turn.acknowledged else {
            if earlyEvents.count < 64 { earlyEvents.append(payload) }
            return
        }
        guard payload["runId"] as? String == turn.runID else { return }
        let text = Self.assistantText(payload["message"])
        switch payload["state"] as? String {
        case "delta": if !text.isEmpty { onDelta?(text) }
        case "final":
            if text.isEmpty { endTurn(.failure(ConnectionFailure("KITT completed the turn without a spoken text reply."))) }
            else { endTurn(.success(text)) }
        case "error": endTurn(.failure(ConnectionFailure("KITT could not complete the reply. Check the OpenClaw session.")))
        case "aborted": endTurn(.failure(CancellationError()))
        default: break
        }
    }

    private func endTurn(_ result: Result<String, Error>) {
        let turn = activeTurn
        activeTurn = nil
        earlyEvents.removeAll()
        turn?.deadline.cancel()
        turn?.continuation.resume(with: result)
    }

    static func assistantText(_ value: Any?) -> String {
        guard let message = value as? [String: Any], message["role"] as? String == "assistant" else { return "" }
        if let text = message["content"] as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let blocks = message["content"] as? [[String: Any]] ?? []
        return blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
