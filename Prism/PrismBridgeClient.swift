import Foundation

enum BridgeError: LocalizedError {
    case invalidURL
    case notSignedIn
    case sessionExpired
    case rejected(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The bridge server URL must be a valid https address."
        case .notSignedIn:
            return "Open Prism and connect your Discord account first."
        case .sessionExpired:
            return "Your Discord sign-in expired. Open Prism and reconnect."
        case .rejected(let code):
            return "The bridge rejected the update (HTTP \(code))."
        }
    }
}

enum PrismBridgeClient {
    static func endpoint(_ path: String, base: String) throws -> URL {
        guard let url = URL(string: base.trimmed),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            throw BridgeError.invalidURL
        }
        return url.appendingPathComponent(path)
    }

    static func push(_ payload: PresencePayload, bridgeURL: String) async throws {
        var request = URLRequest(url: try endpoint("presence/update", base: bridgeURL))
        guard let token = PrismKeychain.read(key: PrismStorage.keychainToken) else {
            throw BridgeError.notSignedIn
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(payload)

        let (_, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw BridgeError.sessionExpired }
        guard (200...299).contains(code) else { throw BridgeError.rejected(code) }
        UserDefaults.standard.set(Date(), forKey: PrismStorage.lastSync)
    }

    /// Saves a config as the current presence, then syncs it. Used by Shortcuts.
    static func commit(_ config: PresenceConfig) async throws {
        PrismStorage.saveConfig(config)
        NotificationCenter.default.post(name: .prismStoreChanged, object: nil)
        try await push(config.payload(), bridgeURL: PrismStorage.savedBridgeURL)
        NotificationCenter.default.post(name: .prismStoreChanged, object: nil)
    }
}
