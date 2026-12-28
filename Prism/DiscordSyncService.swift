import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import UIKit

@MainActor
@Observable
final class DiscordSyncService: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let callbackScheme = "prism"

    var config: PresenceConfig {
        didSet { PrismStorage.saveConfig(config) }
    }

    var presets: [PresencePreset] {
        didSet { PrismStorage.savePresets(presets) }
    }

    private(set) var isConnected = false
    private(set) var isBusy = false
    private(set) var connectedUsername: String?
    private(set) var avatarURL: URL?
    private(set) var statusMessage = "Not connected"
    private(set) var lastError: String?
    private(set) var lastSyncDate: Date?
    private(set) var stayMinutes = PrismStorage.stayMinutes
    private(set) var stayUntil: Date?
    private(set) var syncIssue: String?
    private(set) var notice: String?
    private(set) var shortcutError: String?
    private(set) var rotating = PrismStorage.rotationOn
    private(set) var enabled = !PrismStorage.disabled
    private(set) var paused = PrismStorage.paused != nil

    private var rotation: Task<Void, Never>?

    private var retry: Task<Void, Never>?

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
        super.init()
        PrismKeychain.delete(key: PrismStorage.oldKeychainToken)
        refreshAccount()
    }

    func reload() {
        config = PrismStorage.loadConfig()
        presets = PrismStorage.loadPresets()
        refreshAccount()
    }

    private func refreshAccount() {
        connectedUsername = PrismStorage.profile?.name
        avatarURL = PrismStorage.profile?.avatarURL
        lastSyncDate = UserDefaults.standard.object(forKey: PrismStorage.lastSync) as? Date
        isConnected = PrismStorage.tokens != nil
        stayMinutes = PrismStorage.stayMinutes
        stayUntil = PrismStorage.stayUntil.flatMap { $0 > Date() ? $0 : nil }
        syncIssue = PrismStorage.syncIssue
        notice = PrismStorage.notice
        shortcutError = PrismStorage.shortcutError
        rotating = PrismStorage.rotationOn
        enabled = !PrismStorage.disabled
        paused = PrismStorage.paused != nil
        if !rotating { stopLoop() }
        if isConnected {
            statusMessage = connectedUsername.map { "Connected as \($0)" } ?? "Connected to Discord"
        } else {
            statusMessage = "Not connected"
        }
    }

    // MARK: - Presence

    func sync() async {
        lastError = nil
        retry?.cancel()
        isBusy = true
        defer { isBusy = false }

        var updated = config
        updated.roundIcon = nil
        updated.ensureTimerRunning()
        PrismStorage.resumeCountdown(&updated)
        config = updated

        do {
            try await DiscordAPI.shared.publish(updated)
            refreshAccount()
            statusMessage = updated.isIdle ? "Presence cleared" : "Sent to Discord"
        } catch {
            report(error)
        }
    }

    /// Shows a failure once, and tries again by itself after a rate limit.
    private func report(_ error: Error) {
        refreshAccount()
        PrismStorage.log("Error: \(error.localizedDescription)")
        // The "Not synced" notice already carries the message.
        if syncIssue != error.localizedDescription { lastError = error.localizedDescription }
        guard case DiscordError.rateLimited(let wait) = error, wait <= 300 else { return }
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait + 1))
            guard !Task.isCancelled, PrismStorage.pending != nil else { return }
            await self?.resend()
        }
    }

    private func resend() async {
        do {
            try await DiscordAPI.shared.renew()
            refreshAccount()
        } catch {
            report(error)
        }
    }

    /// Renews a presence that is still showing, and retries one that didn't go through.
    func keepAlive() async {
        guard isConnected, !isBusy, PrismStorage.holdReason == nil else { return }
        if PrismStorage.rotationOn && PrismStorage.pending == nil {
            // The server steps through the list itself; otherwise the app has to.
            if !PrismStorage.serverRotating { runRotation() }
            if needsRestyle { await resend() }
            return
        }
        // Don't re-send what was only just sent: that is how rate limits happen.
        let stale = lastSyncDate.map { Date().timeIntervalSince($0) > 5 * 60 } ?? true
        let restyle = needsRestyle
        // Keeps the server's sign-in for websites fresh even with nothing showing.
        if PrismStorage.siteDetection && PrismStorage.pending == nil && onDiscord == nil {
            await setSiteDetection(true)
            return
        }
        guard PrismStorage.pending != nil || restyle || (PrismStorage.showing != nil && stale) else { return }
        await resend()
    }

    /// Adaptive icons follow the device, so send again when it changes between light and dark.
    func appearanceChanged() async {
        guard isConnected, needsRestyle else { return }
        // Let anything already being sent finish first.
        for _ in 0..<10 where isBusy { try? await Task.sleep(for: .seconds(1)) }
        if needsRestyle { await resend() }
    }

    /// What Discord is showing, including a status only the server is still keeping.
    private var onDiscord: PresenceConfig? {
        if let shown = PrismStorage.showing { return shown }
        let kept = PrismStorage.stayUntil.map { $0 > Date() } ?? false
        return kept ? PrismStorage.published : nil
    }

    private var needsRestyle: Bool {
        guard let shown = onDiscord, shown.platform == "ios", PrismStorage.iconStyle == "adaptive",
              IconShape.isAppIcon(shown.largeImage) else { return false }
        return PrismStorage.sentDarkIcon != (UIScreen.main.traitCollection.userInterfaceStyle == .dark)
    }

    /// Re-sends the current status after a setting that changes how it looks.
    func refreshAppearance() async {
        guard isConnected, PrismStorage.showing != nil else { return }
        // The app's own settings replace anything a shortcut chose for one status.
        PrismStorage.published?.roundIcon = nil
        await resend()
    }

    /// A link from the share sheet or the URL scheme.
    func shareYouTube(_ link: String) async {
        lastError = nil
        retry?.cancel()
        guard isConnected else {
            lastError = DiscordError.notSignedIn.localizedDescription
            return
        }
        isBusy = true
        statusMessage = "Getting the video..."
        defer { isBusy = false }
        do {
            let video = try await DiscordAPI.shareYouTube(link)
            reload()
            statusMessage = "Watching \(video.title)"
        } catch {
            reload()
            report(error)
        }
    }

    func setStayOnline(minutes: Int) async {
        lastError = nil
        stayMinutes = minutes
        do {
            try await DiscordAPI.shared.setStayOnline(minutes: minutes)
        } catch {
            lastError = error.localizedDescription
        }
        refreshAccount()
        if PrismStorage.rotationOn && !PrismStorage.serverRotating { runRotation() }
    }

    func setSiteDetection(_ on: Bool) async {
        lastError = nil
        do {
            try await DiscordAPI.shared.setSiteDetection(on)
        } catch {
            lastError = error.localizedDescription
        }
        refreshAccount()
    }

    // MARK: - Rotation

    func startRotation() async {
        guard !PrismStorage.disabled else {
            lastError = "Prism is turned off."
            return
        }
        guard isConnected, var first = PrismStorage.rotationItems.first, PrismStorage.rotationItems.count > 1 else {
            lastError = isConnected ? "Choose at least two presets to rotate." : DiscordError.notSignedIn.localizedDescription
            return
        }
        lastError = nil
        stopLoop()
        first.restartTimer()
        PrismStorage.rotationOn = true
        config = first
        do {
            try await DiscordAPI.shared.publish(first, rotating: true)
            refreshAccount()
            if !PrismStorage.serverRotating { runRotation() }
        } catch {
            report(error)
        }
    }

    func stopRotation() {
        stopLoop()
        PrismStorage.rotationOn = false
        rotating = false
        // Tell the server to stop stepping. It goes back to the first preset.
        if PrismStorage.serverRotating { Task { await resend() } }
    }

    private func stopLoop() {
        rotation?.cancel()
        rotation = nil
    }

    /// Without Stay online, iOS only lets the list advance while Prism is open.
    /// Calling this again leaves a running loop, and its place in the list, alone.
    private func runRotation() {
        guard rotation == nil else { return }
        rotation = Task { [weak self] in
            var index = 0
            var turn = Date().addingTimeInterval(TimeInterval(PrismStorage.rotationMinutes * 60))
            while !Task.isCancelled {
                // Wake at least every 10 minutes, so a long turn doesn't lapse.
                try? await Task.sleep(for: .seconds(min(max(turn.timeIntervalSinceNow, 1), 600)))
                let items = PrismStorage.rotationItems
                guard !Task.isCancelled else { return }
                guard PrismStorage.rotationOn, !PrismStorage.serverRotating, items.count > 1 else { break }
                if Date() < turn {
                    await self?.resend()
                    continue
                }
                turn = Date().addingTimeInterval(TimeInterval(PrismStorage.rotationMinutes * 60))
                index += 1
                var next = items[index % items.count]
                next.restartTimer()
                self?.config = next
                do {
                    try await DiscordAPI.shared.publish(next, rotating: true)
                    self?.refreshAccount()
                } catch {
                    self?.report(error)
                }
            }
            if !Task.isCancelled { self?.rotation = nil }
        }
    }

    func activate(_ preset: PresencePreset) {
        var next = preset.config
        next.restartTimer()
        config = next
        Task { await sync() }
    }

    func clearPresence() {
        PrismStorage.forgetVideo()
        PrismStorage.shortcutError = nil
        stopLoop()
        PrismStorage.rotationOn = false
        config = .idle
        lastError = nil
        retry?.cancel()
        PrismStorage.generation += 1
        Task {
            isBusy = true
            defer { isBusy = false }
            do {
                try await DiscordAPI.shared.clear(everywhere: true)
                refreshAccount()
                statusMessage = "Presence cleared"
            } catch {
                report(error)
            }
        }
    }

    func setEnabled(_ on: Bool) async {
        lastError = nil
        retry?.cancel()
        stopLoop()
        enabled = on
        do {
            try await DiscordAPI.shared.setEnabled(on)
        } catch {
            report(error)
        }
        refreshAccount()
    }

    func togglePause() async {
        lastError = nil
        retry?.cancel()
        stopLoop()
        isBusy = true
        defer { isBusy = false }
        do {
            if paused {
                try await DiscordAPI.shared.resume()
                config = PrismStorage.loadConfig()
            } else {
                try await DiscordAPI.shared.pause()
            }
            refreshAccount()
        } catch {
            report(error)
        }
    }

    var canRestore: Bool { PrismStorage.previous != nil }

    /// Goes back to the status shown before this one.
    func restorePrevious() async {
        guard var earlier = PrismStorage.previous else { return }
        earlier.roundIcon = nil
        earlier.restartTimer()
        config = earlier
        await sync()
    }

    func restartTimer() {
        PrismStorage.forgetCountdown(config)
        config.restartTimer()
        Task { await sync() }
    }

    /// Puts an app picked from search on the profile.
    func show(_ app: AppInfo) {
        PrismStorage.remember(app)
        var next = AppStatus.config(named: app.shortName, found: app,
                                    preset: PrismStorage.preset(named: app.shortName),
                                    useRich: PrismStorage.richApps)
        next.restartTimer()
        config = next
        Task { await sync() }
    }

    func refreshProfile() async {
        guard isConnected else { return }
        try? await DiscordAPI.shared.refreshProfile()
        refreshAccount()
    }

    /// Gives presets named after an app that app's icon.
    func fillPresetIcons() async {
        for preset in presets where preset.config.largeImage.trimmed.isEmpty
            && !["idle", "gaming", "prism", "new preset"].contains(preset.name.lowercased()) {
            guard let app = await AppCatalog.lookup(preset.name),
                  let index = presets.firstIndex(where: { $0.id == preset.id }),
                  presets[index].config.largeImage.trimmed.isEmpty else { continue }
            presets[index].config.largeImage = app.iconURL
            presets[index].config.largeImageText = app.shortName
        }
    }

    // MARK: - Presets

    func upsert(_ preset: PresencePreset) {
        var value = preset
        value.name = uniqueName(value.name, excluding: value.id)
        value.config.timerStartedAt = nil
        // These belong to one shortcut run, not to the preset.
        value.config.roundIcon = nil
        value.config.sourceApp = nil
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
        case .youtube(let link):
            Task { await shareYouTube(link) }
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
            URLQueryItem(name: "client_id", value: DiscordAPI.clientID),
            URLQueryItem(name: "redirect_uri", value: DiscordAPI.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: DiscordAPI.scopes),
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
            lastError = items["error"] == "invalid_scope"
                ? "This Discord app doesn't have the Social SDK turned on yet (invalid_scope)."
                : message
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
            try await DiscordAPI.shared.signIn(code: code, verifier: verifier)
            refreshAccount()
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Sign-in failed"
        }
    }

    func disconnect() {
        pendingCodeVerifier = nil
        pendingState = nil
        lastError = nil
        retry?.cancel()
        Task {
            try? await DiscordAPI.shared.clear(everywhere: true)
            await DiscordAPI.shared.stopWatching()
            await DiscordAPI.shared.revoke()
            PrismStorage.signOut()
            refreshAccount()
        }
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
