import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import UIKit

private struct BridgeAuthResponse: Decodable {
    let accessToken: String?
    let username: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case username
    }
}

@MainActor
@Observable
final class DiscordSyncService: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let clientID = "1585052465496195116"
    static let redirectURI = "prism://OAuthCallback"
    static let callbackScheme = "prism"

    var config: PresenceConfig {
        didSet { PrismStorage.saveConfig(config) }
    }

    var presets: [PresencePreset] {
        didSet { PrismStorage.savePresets(presets) }
    }

    var bridgeBaseURL: String {
        didSet { UserDefaults.standard.set(bridgeBaseURL, forKey: PrismStorage.bridgeURL) }
    }

    private(set) var isConnected = false
    private(set) var isBusy = false
    private(set) var connectedUsername: String?
    private(set) var statusMessage = "Not connected"
    private(set) var lastError: String?
    private(set) var lastSyncDate: Date?

    private var authSession: ASWebAuthenticationSession?
    private var pendingCodeVerifier: String?
    private var pendingState: String?

    /// Presets with favorites first, otherwise in saved order.
    var sortedPresets: [PresencePreset] {
        presets.filter(\.isFavorite) + presets.filter { !$0.isFavorite }
    }

    override init() {
        config = PrismStorage.loadConfig()
        presets = PrismStorage.loadPresets()
        bridgeBaseURL = PrismStorage.savedBridgeURL
        super.init()
        PrismKeychain.allowAccessWhileLocked(key: PrismStorage.keychainToken)
        refreshAccount()
    }

    func reload() {
        config = PrismStorage.loadConfig()
        presets = PrismStorage.loadPresets()
        refreshAccount()
    }

    private func refreshAccount() {
        connectedUsername = UserDefaults.standard.string(forKey: PrismStorage.username)
        lastSyncDate = UserDefaults.standard.object(forKey: PrismStorage.lastSync) as? Date
        isConnected = PrismKeychain.read(key: PrismStorage.keychainToken) != nil
        if isConnected {
            statusMessage = connectedUsername.map { "Connected as \($0)" } ?? "Connected to Discord"
        } else {
            statusMessage = "Not connected"
        }
    }

    // MARK: - Presence

    func sync() async {
        lastError = nil
        isBusy = true
        defer { isBusy = false }

        var updated = config
        updated.ensureTimerRunning()
        config = updated

        do {
            try await PrismBridgeClient.push(updated.payload(), bridgeURL: bridgeBaseURL)
            lastSyncDate = Date()
            statusMessage = "Saved to bridge"
        } catch BridgeError.sessionExpired {
            disconnect()
            lastError = BridgeError.sessionExpired.localizedDescription
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Sync failed"
        }
    }

    func activate(_ preset: PresencePreset) {
        var next = preset.config
        next.restartTimer()
        config = next
        Task { await sync() }
    }

    func clearPresence() {
        config = .idle
        Task { await sync() }
    }

    func restartTimer() {
        config.restartTimer()
        Task { await sync() }
    }

    // MARK: - Presets

    func upsert(_ preset: PresencePreset) {
        var value = preset
        value.name = uniqueName(value.name, excluding: value.id)
        value.config.timerStartedAt = nil
        if let index = presets.firstIndex(where: { $0.id == value.id }) {
            presets[index] = value
        } else {
            presets.append(value)
        }
    }

    func duplicate(_ preset: PresencePreset) {
        var copy = preset
        copy.id = UUID()
        copy.isFavorite = false
        upsert(copy)
    }

    func delete(_ preset: PresencePreset) {
        presets.removeAll { $0.id == preset.id }
    }

    func toggleFavorite(_ preset: PresencePreset) {
        guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[index].isFavorite.toggle()
    }

    /// Names are how Shortcuts and URLs find presets, so keep them distinct.
    private func uniqueName(_ name: String, excluding id: UUID) -> String {
        let base = name.trimmed.isEmpty ? "Preset" : name.trimmed
        let taken = Set(presets.filter { $0.id != id }.map { $0.name.lowercased() })
        var candidate = base
        var number = 2
        while taken.contains(candidate.lowercased()) {
            candidate = "\(base) \(number)"
            number += 1
        }
        return candidate
    }

    // MARK: - Incoming URLs

    func handleIncomingURL(_ url: URL) {
        switch PrismLink.parse(url) {
        case .update(let params):
            var next = config
            PrismLink.apply(params, to: &next)
            config = next
            Task { await sync() }
        case .preset(let name):
            if let preset = PrismStorage.preset(named: name) {
                activate(preset)
            } else {
                lastError = "No preset named \"\(name)\"."
            }
        case .clear:
            clearPresence()
        case .oauthCallback:
            handleCallbackURL(url)
        case nil:
            break
        }
    }

    // MARK: - OAuth2 Sign In (PKCE)

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
            return activeScene?.windows.first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
        }
    }

    func connectDiscord() {
        lastError = nil
        isBusy = true
        statusMessage = "Opening Discord sign-in..."

        let verifier = Self.randomURLSafeString(byteCount: 32)
        let state = Self.randomURLSafeString(byteCount: 16)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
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
            lastError = "Could not construct the Discord sign-in URL."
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
                        self.statusMessage = "Sign-in canceled"
                    } else {
                        self.lastError = error.localizedDescription
                        self.statusMessage = "Sign-in failed"
                    }
                    return
                }
                if let callbackURL {
                    self.handleCallbackURL(callbackURL)
                } else {
                    self.lastError = "Discord did not return a callback."
                }
            }
        }

        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session

        if !session.start() {
            isBusy = false
            lastError = "Unable to start the sign-in session."
        }
    }

    private func handleCallbackURL(_ url: URL) {
        let items = PrismLink.queryItems(url)

        // Only accept a callback that answers a sign-in this app started.
        guard let expected = pendingState, items["state"] == expected,
              let verifier = pendingCodeVerifier else { return }
        pendingState = nil
        pendingCodeVerifier = nil

        if let message = items["error_description"] ?? items["error"] {
            lastError = message
            statusMessage = "Discord returned an error"
            return
        }
        guard let code = items["code"], !code.isEmpty else {
            lastError = "No authorization code in the callback."
            return
        }
        Task { await exchange(code: code, verifier: verifier) }
    }

    private func exchange(code: String, verifier: String) async {
        isBusy = true
        defer { isBusy = false }

        do {
            var request = URLRequest(url: try PrismBridgeClient.endpoint("auth/exchange", base: bridgeBaseURL))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "code": code,
                "redirect_uri": Self.redirectURI,
                "code_verifier": verifier
            ])
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status),
                  let decoded = try? JSONDecoder().decode(BridgeAuthResponse.self, from: data),
                  let token = decoded.accessToken else {
                lastError = "Token exchange failed (HTTP \(status))."
                statusMessage = "Sign-in failed"
                return
            }
            PrismKeychain.save(key: PrismStorage.keychainToken, value: token)
            if let username = decoded.username {
                UserDefaults.standard.set(username, forKey: PrismStorage.username)
            }
            refreshAccount()
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Could not reach the bridge"
        }
    }

    func disconnect() {
        PrismKeychain.delete(key: PrismStorage.keychainToken)
        UserDefaults.standard.removeObject(forKey: PrismStorage.username)
        pendingCodeVerifier = nil
        pendingState = nil
        lastError = nil
        refreshAccount()
    }

    private static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
