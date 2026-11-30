import Foundation
import CryptoKit

private func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw ConnectionFailure("FAILED: \(message)") }
}

@MainActor final class FakeSocket: @preconcurrency GatewaySocket {
    var maximumMessageSize = 0
    var frames: [URLSessionWebSocketTask.Message] = []
    var waiter: CheckedContinuation<URLSessionWebSocketTask.Message, Error>?
    var sent: [[String: Any]] = []
    var handler: (([String: Any]) throws -> Void)?
    var closed = false
    func resume() { emit(["type": "event", "event": "connect.challenge", "payload": ["nonce": "test-nonce", "ts": 1737264000000]]) }
    func receive() async throws -> URLSessionWebSocketTask.Message {
        if !frames.isEmpty { return frames.removeFirst() }
        if closed { throw CancellationError() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        let data: Data
        switch message { case .data(let bytes): data = bytes; case .string(let value): data = Data(value.utf8); @unknown default: throw CancellationError() }
        let frame = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        sent.append(frame)
        try handler?(frame)
    }
    func cancel(with: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        closed = true
        waiter?.resume(throwing: CancellationError()); waiter = nil
    }
    func emit(_ frame: [String: Any]) {
        let value = URLSessionWebSocketTask.Message.data(try! JSONSerialization.data(withJSONObject: frame))
        if let waiter { self.waiter = nil; waiter.resume(returning: value) }
        else { frames.append(value) }
    }
    func response(_ frame: [String: Any], payload: [String: Any]) {
        emit(["type": "res", "id": frame["id"]!, "ok": true, "payload": payload])
    }
    func chat(run: String, session: String, state: String, text: String) {
        emit(["type": "event", "event": "chat", "payload": ["runId": run, "sessionKey": session, "state": state,
            "message": ["role": "assistant", "content": [["type": "text", "text": text]]]]])
    }
}

@main struct GatewayProtocolChecks {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--probe") {
            let socket = URLSession.shared.webSocketTask(with: URL(string: CommandLine.arguments.last!)!)
            socket.resume()
            defer { socket.cancel(with: .normalClosure, reason: nil) }
            let result = try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask {
                    let message = try await socket.receive()
                    switch message { case .data(let data): return data; case .string(let text): return Data(text.utf8); @unknown default: throw CancellationError() }
                }
                group.addTask { try await Task.sleep(for: .seconds(8)); socket.cancel(with: .goingAway, reason: nil); throw ConnectionFailure("Live challenge timed out") }
                defer { group.cancelAll() }
                return try await group.next()!
            }
            let frame = try JSONSerialization.jsonObject(with: result) as! [String: Any]
            try check(frame["event"] as? String == "connect.challenge", "live OpenClaw challenge")
            let payload = frame["payload"] as! [String: Any]
            try check(!(payload["nonce"] as? String ?? "").isEmpty && payload["ts"] is NSNumber, "live challenge has nonce and timestamp")
            print("PASS: secure KITT Mac Studio WebSocket delivers a valid OpenClaw challenge; no credentials or chat sent")
            return
        }
        let identity = GatewayIdentity(key: Curve25519.Signing.PrivateKey())
        let scopes = ["operator.read", "operator.write"]
        let proof = try identity.proof(nonce: "test-nonce", timestamp: 1737264000000, token: "fixture", scopes: scopes)
        let expected = ["v3", identity.id, "gateway-client", "ui", "operator", scopes.joined(separator: ","), "1737264000000", "fixture", "test-nonce", "visionos", "apple-vision-pro"].joined(separator: "|")
        let encoded = proof["signature"] as! String
        var b64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        try check(identity.key.publicKey.isValidSignature(Data(base64Encoded: b64)!, for: Data(expected.utf8)), "challenge-bound signature")
        try check(identity.id.count == 64, "stable public-key fingerprint")
        for bad in ["http://example.com", "wss://fixture:placeholder@localhost", "wss://example.com/?token=secret"] {
            do { _ = try ConnectionProfile.validatedURL(bad, schemes: ["wss"]); throw ConnectionFailure("FAILED: insecure/embedded credential address accepted") }
            catch let error as ConnectionFailure where !error.message.hasPrefix("FAILED:") { }
        }
        try check(OpenClawGateway.assistantText(["role": "tool", "content": "do not speak"]) == "", "tool output excluded")
        try check(OpenClawGateway.assistantText(["role": "assistant", "content": [["type": "thinking", "text": "private"], ["type": "text", "text": "Hello Paul"]]]) == "Hello Paul", "only assistant text spoken")
        var profile = ConnectionProfile()
        profile.gatewayURL = "wss://fixture.invalid"
        let socket = FakeSocket()
        var identitiesWritten = 0
        let gateway = OpenClawGateway(socketFactory: { _ in socket }, identityLoader: { identity }, credentialReader: { _ in nil }, credentialWriter: { _, account in
            try check(account == "device:wss://fixture.invalid", "credential bound to endpoint")
            identitiesWritten += 1
        })
        socket.handler = { frame in
            if frame["method"] as? String == "connect" {
                let params = frame["params"] as! [String: Any]
                try check(params["scopes"] as? [String] == scopes, "only read/write scopes requested")
                socket.response(frame, payload: ["type": "hello-ok", "auth": ["deviceToken": "fixture-device-token", "scopes": scopes]])
            } else if frame["method"] as? String == "chat.send" {
                let params = frame["params"] as! [String: Any]
                try check(params["message"] as? String == "Hello KITT", "spoken words sent")
                // A final arriving before the send ACK must survive; unrelated runs must not win.
                socket.chat(run: "unrelated", session: profile.sessionKey, state: "final", text: "Wrong reply")
                socket.chat(run: "server-run", session: "agent:carplay:phone", state: "final", text: "Phone reply")
                socket.chat(run: "server-run", session: profile.sessionKey, state: "final", text: "Good morning, Paul.")
                socket.response(frame, payload: ["runId": "server-run", "status": "started"])
            }
        }
        try await gateway.connect(profile)
        try check(gateway.isConnected && identitiesWritten == 1, "pairing token saved")
        let reply = try await gateway.reply(to: "Hello KITT", sessionKey: profile.sessionKey)
        try check(reply == "Good morning, Paul.", "early events correlated by run and session")
        socket.handler = { frame in
            if frame["method"] as? String == "chat.send" { socket.response(frame, payload: ["runId": "cancelled-run"]) }
            if frame["method"] as? String == "chat.abort" { socket.response(frame, payload: [:]) }
        }
        let pending = Task { try await gateway.reply(to: "stop test", sessionKey: profile.sessionKey) }
        try await Task.sleep(for: .milliseconds(20))
        gateway.cancelReply()
        do { _ = try await pending.value; throw ConnectionFailure("FAILED: stopped turn returned a reply") }
        catch is CancellationError { }
        socket.chat(run: "cancelled-run", session: profile.sessionKey, state: "final", text: "Late reply")
        gateway.disconnect()
        try check(!gateway.isConnected, "disconnect clears readiness")
        let rejectedSocket = FakeSocket()
        let rejected = OpenClawGateway(socketFactory: { _ in rejectedSocket }, identityLoader: { identity }, credentialReader: { _ in nil }, credentialWriter: { _, _ in })
        rejectedSocket.handler = { frame in
            rejectedSocket.emit(["type": "res", "id": frame["id"]!, "ok": false, "error": ["code": "NOT_PAIRED", "details": ["code": "PAIRING_REQUIRED", "requestId": "approval-fixture"]]])
        }
        do { try await rejected.connect(profile); throw ConnectionFailure("FAILED: unapproved pairing accepted") }
        catch let error as ConnectionFailure { try check(error.message.contains("Approve KITT Vision Pro"), "pairing rejection explains next step") }
        print("PASS: signature, endpoint validation, assistant-only parsing, pairing storage, early and unrelated events, cancellation, disconnect, approval-required handling")
    }
}
