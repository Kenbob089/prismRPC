import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import UIKit

@MainActor
@Observable
final class DiscordSyncService: NSObject, ASWebAuthenticationPresentationContextProviding {
    // Discord OAuth2 configuration
    static let clientID = "1585052465496195116"
    static let redirectURI = "prism://OAuthCallback"
    static let callbackScheme = "prism"

    // Optional HTTPS bridge endpoint for exchanging OAuth codes / pushing Rich Presence
    // Leave blank to use local OAuth preview state until a backend bridge is deployed.
    var bridgeBaseURL: String {
        didSet { UserDefaults.standard.set(bridgeBaseURL, forKey: Keys.bridgeURL) }
    }

    // Presence fields
    var activityTitle: String {
        didSet { UserDefaults.standard.set(activityTitle, forKey: Keys.activityTitle) }
    }
    var activityDetails: String {
        didSet { UserDefaults.standard.set(activityDetails, forKey: Keys.activityDetails) }
    }
    var activityState: String {
        didSet { UserDefaults.standard.set(activityState, forKey: Keys.activityState) }
    }

    // Connection state
    private(set) var isConnected: Bool = false
    private(set) var isBusy: Bool = false
    private(set) var connectedUsername: String?
    private(set) var lastAuthCode: String?
    private(set) var statusMessage: String = "Not connected to Discord."
    private(set) var lastError: String?
    private(set) var lastSyncDate: Date?

    private var authSession: ASWebAuthenticationSession?
    private var pendingCodeVerifier: String?
    private var pendingState: String?

    private enum Keys {
        static let bridgeURL = "prism.bridgeBaseURL"
        static let activityTitle = "prism.activityTitle"
        static let activityDetails = "prism.activityDetails"
        static let activityState = "prism.activityState"
        static let username = "prism.connectedUsername"
        static let keychainToken = "prism.discord.accessToken"
    }

    override init() {
        self.bridgeBaseURL = UserDefaults.standard.string(forKey: Keys.bridgeURL) ?? ""
        self.activityTitle = UserDefaults.standard.string(forKey: Keys.activityTitle) ?? "Prism"
        self.activityDetails = UserDefaults.standard.string(forKey: Keys.activityDetails) ?? "Online on iOS"
        self.activityState = UserDefaults.standard.string(forKey: Keys.activityState) ?? "Active"
        self.connectedUsername = UserDefaults.standard.string(forKey: Keys.username)
        super.init()

        if KeychainHelper.read(key: Keys.keychainToken) != nil {
            self.isConnected = true
            self.statusMessage = connectedUsername.map { "Connected as \($0)" } ?? "Connected to Discord."
        }
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
            return activeScene?.windows.first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
        }
    }

    // MARK: - OAuth2 Sign In (PKCE)

    func connectDiscord() {
        lastError = nil
        isBusy = true
        statusMessage = "Opening Discord sign-in..."

        let verifier = Self.generateCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        let state = Self.generateState()

        pendingCodeVerifier = verifier
        pendingState = state

        var components = URLComponents(string: "https://discord.com/oauth2/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "identify"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]

        guard let authURL = components.url else {
            isBusy = false
            lastError = "Could not construct Discord authorization URL."
            return
        }

        let session = ASWebAuthenticationSession(
            url: authURL,
            callbackURLScheme: Self.callbackScheme
        ) { [weak self] callbackURL, error in
            Task { @MainActor in
                guard let self else { return }
                self.isBusy = false
                if let error {
                    if (error as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        self.statusMessage = "Sign-in canceled."
                    } else {
                        self.lastError = error.localizedDescription
                        self.statusMessage = "Sign-in failed."
                    }
                    return
                }

                guard let callbackURL else {
                    self.lastError = "Missing callback URL from Discord."
                    return
                }

                self.handleCallbackURL(callbackURL)
            }
        }

        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session

        if !session.start() {
            isBusy = false
            lastError = "Unable to start authentication session."
        }
    }

    func handleCallbackURL(_ url: URL) {
        guard url.scheme?.lowercased() == Self.callbackScheme else { return }

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            lastError = "Invalid callback URL."
            return
        }

        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        if let errorDesc = items["error_description"] ?? items["error"] {
            lastError = errorDesc
            statusMessage = "Discord returned an error."
            return
        }

        if let expectedState = pendingState, let returnedState = items["state"], returnedState != expectedState {
            lastError = "OAuth state mismatch. Please try connecting again."
            statusMessage = "Sign-in rejected."
            return
        }

        guard let code = items["code"], !code.isEmpty else {
            lastError = "No authorization code found in callback."
            return
        }

        lastAuthCode = code
        lastError = nil

        let trimmedBridge = bridgeBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBridge.isEmpty {
            Task { await exchangeCodeWithBridge(code: code, bridgeURLString: trimmedBridge) }
        } else {
            isConnected = true
            statusMessage = "Authorized with Discord. Add a bridge URL to exchange the token and sync live presence."
        }
    }

    func disconnect() {
        KeychainHelper.delete(key: Keys.keychainToken)
        UserDefaults.standard.removeObject(forKey: Keys.username)
        isConnected = false
        connectedUsername = nil
        lastAuthCode = nil
        pendingCodeVerifier = nil
        pendingState = nil
        lastError = nil
        statusMessage = "Disconnected from Discord."
    }

    // MARK: - Bridge Calls

    private func exchangeCodeWithBridge(code: String, bridgeURLString: String) async {
        guard let url = URL(string: bridgeURLString)?.appendingPathComponent("auth/exchange") else {
            lastError = "Invalid bridge URL."
            return
        }

        isBusy = true
        defer { isBusy = false }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: String] = [
            "code": code,
            "redirect_uri": Self.redirectURI,
            "code_verifier": pendingCodeVerifier ?? ""
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                lastError = "Bridge token exchange failed."
                return
            }

            if let decoded = try? JSONDecoder().decode(BridgeAuthResponse.self, from: data) {
                if let token = decoded.accessToken {
                    KeychainHelper.save(key: Keys.keychainToken, value: token)
                }
                if let username = decoded.username {
                    connectedUsername = username
                    UserDefaults.standard.set(username, forKey: Keys.username)
                }
                isConnected = true
                statusMessage = connectedUsername.map { "Connected as \($0)" } ?? "Connected via bridge."
            }
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Could not reach bridge server."
        }
    }

    func syncPresence() async {
        lastError = nil
        let trimmedBridge = bridgeBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedBridge.isEmpty else {
            lastError = "Enter your bridge server URL in Settings before syncing presence."
            return
        }

        guard let url = URL(string: trimmedBridge)?.appendingPathComponent("presence/update") else {
            lastError = "Invalid bridge URL."
            return
        }

        isBusy = true
        defer { isBusy = false }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = KeychainHelper.read(key: Keys.keychainToken) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let payload = PresencePayload(
            title: activityTitle,
            details: activityDetails,
            state: activityState,
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )

        do {
            request.httpBody = try JSONEncoder().encode(payload)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                lastError = "Presence sync rejected by bridge."
                return
            }
            lastSyncDate = Date()
            statusMessage = "Presence synced."
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Sync failed."
        }
    }

    // MARK: - PKCE Helpers

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    private static func generateState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }
}

// MARK: - Supporting Models

struct PresencePayload: Codable {
    let title: String
    let details: String
    let state: String
    let updatedAt: String
}

struct BridgeAuthResponse: Codable {
    let accessToken: String?
    let username: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case username
    }
}

// MARK: - Base64URL Helper

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Minimal Keychain Helper

private enum KeychainHelper {
    static func save(key: String, value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    static func read(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}
