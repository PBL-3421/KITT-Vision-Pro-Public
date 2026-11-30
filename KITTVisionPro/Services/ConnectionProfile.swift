import Foundation
import Security
import CryptoKit

struct ConnectionProfile: Codable, Equatable {
    var gatewayURL = ""
    var sessionKey = "agent:main:vision-pro"
    var speechURL = ""
    var sampleRate: Double = 24000

    static func load() -> Self {
        var profile = Self()
        if let data = UserDefaults.standard.data(forKey: "kitt.connection"),
           let saved = try? JSONDecoder().decode(Self.self, from: data) { profile = saved }
        // Non-secret simulator convenience; credentials never come from launch arguments.
        let arguments = ProcessInfo.processInfo.arguments
        if profile.gatewayURL.isEmpty, let index = arguments.firstIndex(of: "--gateway-url"),
           arguments.indices.contains(index + 1) { profile.gatewayURL = arguments[index + 1] }
        return profile
    }
    func save() throws {
        UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: "kitt.connection")
    }
    func gateway() throws -> URL { try Self.validatedURL(gatewayURL, schemes: ["wss"]) }
    func speech() throws -> URL { try Self.validatedURL(speechURL, schemes: ["https"]) }
    static func validatedURL(_ value: String, schemes: [String]) throws -> URL {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              schemes.contains(url.scheme?.lowercased() ?? "") else {
            throw ConnectionFailure("Enter a secure \(schemes.joined(separator: " or ")) address without embedded credentials.")
        }
        return url
    }
}

struct OpenClawSetupCode: Decodable {
    let url: String
    let bootstrapToken: String
    let expiresAtMs: Int64?

    static func token(from input: String, for gateway: URL) throws -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPrefix = trimmed.lowercased().hasPrefix("oc-pair://")
        let code = hasPrefix ? String(trimmed.dropFirst("oc-pair://".count)) : trimmed
        guard code.utf8.allSatisfy({ $0 < 128 }) else {
            if hasPrefix { throw ConnectionFailure("Enter a valid OpenClaw setup code.") }
            return nil
        }
        let base64 = code.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padded = base64.padding(toLength: (base64.count + 3) / 4 * 4, withPad: "=", startingAt: 0)
        guard let data = Data(base64Encoded: padded),
              let setup = try? JSONDecoder().decode(Self.self, from: data),
              !setup.bootstrapToken.isEmpty else {
            if hasPrefix { throw ConnectionFailure("Enter a valid OpenClaw setup code.") }
            return nil
        }
        let target = try ConnectionProfile.validatedURL(setup.url, schemes: ["wss"])
        guard target.host?.lowercased() == gateway.host?.lowercased(),
              (target.port ?? 443) == (gateway.port ?? 443),
              (target.path.isEmpty ? "/" : target.path) == (gateway.path.isEmpty ? "/" : gateway.path) else {
            throw ConnectionFailure("This setup code is for a different OpenClaw gateway.")
        }
        if let expiresAtMs = setup.expiresAtMs, Double(expiresAtMs) <= Date().timeIntervalSince1970 * 1000 {
            throw ConnectionFailure("This OpenClaw setup code has expired.")
        }
        return setup.bootstrapToken
    }
}

struct ConnectionFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Tokens are scoped to the exact service URL; never stored in defaults or source files.
enum SecureStore {
    static func read(_ account: String) throws -> Data? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ConnectionFailure("Unable to read the saved connection credential (\(status)).") }
        return item as? Data
    }
    static func write(_ data: Data, account: String) throws {
        let query = base(account)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var addition = query
            addition[kSecValueData as String] = data
            addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(addition as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ConnectionFailure("Unable to save the connection credential (\(status)).") }
    }
    static func remove(_ account: String) throws {
        let status = SecItemDelete(base(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ConnectionFailure("Unable to reset the saved connection credential (\(status)).")
        }
    }
    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.projecthologram.KITTVisionPro.connection",
         kSecAttrAccount as String: account]
    }
}

struct GatewayIdentity {
    let key: Curve25519.Signing.PrivateKey
    var id: String { SHA256.hash(data: key.publicKey.rawRepresentation).map { String(format: "%02x", $0) }.joined() }
    static func load() throws -> Self {
        if let saved = try SecureStore.read("device-signing-key") {
            return Self(key: try Curve25519.Signing.PrivateKey(rawRepresentation: saved))
        }
        let key = Curve25519.Signing.PrivateKey()
        try SecureStore.write(key.rawRepresentation, account: "device-signing-key")
        return Self(key: key)
    }
    func proof(nonce: String, timestamp: Int64, token: String, scopes: [String]) throws -> [String: Any] {
        let payload = ["v3", id, "gateway-client", "ui", "operator", scopes.joined(separator: ","),
                       String(timestamp), token, nonce, "visionos", "apple-vision-pro"].joined(separator: "|")
        return ["id": id, "publicKey": key.publicKey.rawRepresentation.base64URL,
                "signature": try key.signature(for: Data(payload.utf8)).base64URL,
                "signedAt": timestamp, "nonce": nonce]
    }
}

extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}
