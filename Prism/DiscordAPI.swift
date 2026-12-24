import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Talks to Discord directly from the device. No server of our own is involved.
// Presence uses "headless sessions", which Discord keeps for 20 minutes with no app open.

enum DiscordError: LocalizedError {
    case notSignedIn
    case sessionExpired
    case rejected(Int, String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Open Prism and connect your Discord account first."
        case .sessionExpired:
            return "Your Discord sign-in expired. Open Prism and reconnect."
        case .rejected(let code, let message):
            return "Discord said no (HTTP \(code)): \(message)"
        }
    }
}

struct DiscordTokens: Codable {
    var access: String
    var refresh: String?
    var expiresAt: Date
}

struct DiscordProfile: Codable, Equatable {
    var id: String
    var name: String
    var avatar: String?

    var avatarURL: URL? {
        if let avatar {
            return URL(string: "https://cdn.discordapp.com/avatars/\(id)/\(avatar).png?size=128")
        }
        let index = ((UInt64(id) ?? 0) >> 22) % 6
        return URL(string: "https://cdn.discordapp.com/embed/avatars/\(index).png")
    }
}

struct DiscordActivity: Encodable, Equatable {
    struct Timestamps: Encodable, Equatable {
        var start: String?
        var end: String?
    }
    struct Assets: Encodable, Equatable {
        var large_image: String?
        var large_text: String?
        var small_image: String?
        var small_text: String?
    }
    struct Party: Encodable, Equatable {
        var id: String
        var size: [Int]
    }
    struct Metadata: Encodable, Equatable {
        var button_urls: [String]
    }

    var name: String
    var type: Int
    var application_id: String
    var platform = "ios"
    var details: String?
    var state: String?
    var timestamps: Timestamps?
    var assets: Assets?
    var party: Party?
    var buttons: [String]?
    var metadata: Metadata?

    /// `assetIDs` maps the app's uploaded art names to their Discord IDs.
    init(_ config: PresenceConfig, applicationID: String, assetIDs: [String: String], now: Date = Date()) {
        var safe = config
        safe.normalize()

        func text(_ value: String) -> String? {
            let trimmed = String(value.trimmed.prefix(128))
            return trimmed.count >= 2 ? trimmed : nil
        }
        func image(_ value: String) -> String? {
            switch ImageReference(value) {
            case .secureURL(let url): return url.absoluteString
            case .assetKey: return assetIDs[value.trimmed]
            default: return nil
            }
        }

        name = safe.title.trimmed.isEmpty ? "Prism" : String(safe.title.trimmed.prefix(128))
        switch safe.activityType {
        case .playing: type = 0
        case .listening: type = 2
        case .watching: type = 3
        case .competing: type = 5
        }
        application_id = applicationID
        details = text(safe.details)
        state = text(safe.state)

        if safe.timerMode != .off {
            let start = Int((safe.timerStartedAt ?? now).timeIntervalSince1970)
            let end = safe.timerMode == .countdown ? start + safe.countdownSeconds : nil
            timestamps = Timestamps(start: "\(start * 1000)", end: end.map { "\($0 * 1000)" })
        }

        let art = Assets(large_image: image(safe.largeImage), large_text: text(safe.largeImageText),
                         small_image: image(safe.smallImage), small_text: text(safe.smallImageText))
        if art.large_image != nil || art.small_image != nil { assets = art }

        if safe.partyEnabled {
            party = Party(id: "prism-party", size: [safe.partyCurrent, safe.partyMax])
        }

        let links = safe.buttons.filter(\.isValid).prefix(PresenceConfig.maxButtons)
        if !links.isEmpty {
            buttons = links.map { String($0.label.trimmed.prefix(32)) }
            metadata = Metadata(button_urls: links.map { $0.url.trimmed })
        }
    }
}

/// An actor, so two shortcuts running together can't spend the same refresh token.
actor DiscordAPI {
    static let shared = DiscordAPI()
    static let clientID = "1585052465496195116"
    static let redirectURI = "prism://OAuthCallback"
    static let scopes = "openid identify sdk.social_layer_presence"
    static let sessionLifetime: TimeInterval = 20 * 60

    private let base: String
    private var refreshing: Task<DiscordTokens, Error>?

    init(base: String = "https://discord.com/api/v10") {
        self.base = base
    }

    // MARK: Sign in

    func signIn(code: String, verifier: String) async throws {
        let tokens = try await requestTokens([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "code_verifier": verifier
        ])
        store(tokens)
        try? await refreshProfile()
    }

    /// Name and picture of the signed-in account. The identify scope covers this.
    func refreshProfile() async throws {
        struct User: Decodable {
            let id: String
            let username: String
            let global_name: String?
            let avatar: String?
        }
        let token = try await accessToken()
        let (data, status) = try await send("users/@me", method: "GET", token: token)
        guard status == 200 else { throw failure(status, data) }
        let user = try JSONDecoder().decode(User.self, from: data)
        PrismStorage.profile = DiscordProfile(id: user.id, name: user.global_name ?? user.username, avatar: user.avatar)
    }

    // MARK: Presence

    /// Shows the config on the user's profile, or removes it when idle.
    func publish(_ config: PresenceConfig) async throws {
        if config.isIdle {
            try await clear()
            return
        }
        PrismStorage.generation += 1
        var config = config
        if config.timerMode != .off && config.timerStartedAt == nil { config.restartTimer() }
        let minutes = PrismStorage.stayMinutes
        var token = try await accessToken()
        // The server can only renew for as long as the token it holds is valid.
        let wanted = min(TimeInterval(minutes * 60 + 600), 6 * 24 * 3600)
        if minutes > 0, let expiry = PrismStorage.tokens?.expiresAt, expiry.timeIntervalSinceNow < wanted {
            token = try await accessToken(forceRefresh: true)
        }
        let activity = DiscordActivity(config, applicationID: Self.clientID, assetIDs: await assetIDs(for: config))
        var session = PrismStorage.sessionToken

        var (data, status) = try await postSession(activity, session: session, token: token)
        if status == 401 {
            token = try await accessToken(forceRefresh: true)
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        if (status == 400 || status == 404), session != nil {
            // The old session has probably expired. Start a new one.
            session = nil
            PrismStorage.sessionToken = nil
            (data, status) = try await postSession(activity, session: nil, token: token)
        }
        guard (200...299).contains(status) else {
            PrismStorage.log("Failed to send \(config.title) (HTTP \(status))")
            throw failure(status, data)
        }

        struct Reply: Decodable { let token: String }
        PrismStorage.sessionToken = (try? JSONDecoder().decode(Reply.self, from: data))?.token ?? session
        PrismStorage.published = config
        PrismStorage.markSynced()
        PrismStorage.log("Sent \(config.title)")

        if minutes > 0, let current = PrismStorage.sessionToken {
            try await StayOnline.start(activity, session: current, token: token, minutes: minutes)
        } else if PrismStorage.stayUntil != nil {
            try await StayOnline.stop(token: token, keepStatus: true)
        }
    }

    /// Re-sends what is already showing, without touching its timer.
    func renew() async throws {
        guard var shown = PrismStorage.published else { return }
        // Discord hides a countdown that has ended, so don't send it again.
        if shown.isCountdownExpired() { return }
        if shown.timerStartedAt == nil { shown.ensureTimerRunning() }
        try await publish(shown)
    }

    /// Applies a change to the Stay online setting.
    func setStayOnline(minutes: Int) async throws {
        PrismStorage.stayMinutes = minutes
        if PrismStorage.showing != nil {
            try await renew()
        } else if minutes == 0, PrismStorage.stayUntil != nil {
            try await StayOnline.stop(token: try await accessToken(), keepStatus: true)
        }
    }

    func clear() async throws {
        let generation = PrismStorage.generation
        // Stop renewals first, or the server would bring the status back.
        // If the server can't be reached, still clear Discord, then report it.
        var serverError: Error?
        if PrismStorage.stayUntil != nil {
            do {
                try await StayOnline.stop(token: try await accessToken(), keepStatus: false)
            } catch {
                serverError = error
            }
        }
        // A newer status may have been sent while we waited on the server.
        guard generation == PrismStorage.generation else { return }
        PrismStorage.published = nil
        guard let session = PrismStorage.sessionToken else {
            if let serverError { throw serverError }
            return
        }
        let token = try await accessToken()
        let body = try JSONSerialization.data(withJSONObject: ["token": session])
        let (data, status) = try await send("users/@me/headless-sessions/delete", method: "POST",
                                            token: token, body: body)
        // 400 and 404 mean it is already gone.
        guard (200...299).contains(status) || status == 400 || status == 404 else { throw failure(status, data) }
        PrismStorage.log("Cleared")
        guard generation == PrismStorage.generation else { return }
        PrismStorage.sessionToken = nil
        PrismStorage.markSynced()
        if let serverError { throw serverError }
    }

    private func postSession(_ activity: DiscordActivity, session: String?, token: String) async throws -> (Data, Int) {
        struct Body: Encodable {
            let activities: [DiscordActivity]
            let token: String?
        }
        let body = try JSONEncoder().encode(Body(activities: [activity], token: session))
        return try await send("users/@me/headless-sessions", method: "POST", token: token, body: body)
    }

    /// Uploaded art is referenced by ID, so look names up when a config uses one.
    private func assetIDs(for config: PresenceConfig) async -> [String: String] {
        guard [config.largeImage, config.smallImage].contains(where: { ImageReference($0) == .assetKey }) else { return [:] }
        struct Asset: Decodable {
            let id: String
            let name: String
        }
        guard let (data, _) = try? await send("oauth2/applications/\(Self.clientID)/assets", method: "GET"),
              let list = try? JSONDecoder().decode([Asset].self, from: data) else { return [:] }
        return Dictionary(list.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Tokens

    private func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard let tokens = PrismStorage.tokens else { throw DiscordError.notSignedIn }
        if !forceRefresh, tokens.expiresAt.timeIntervalSinceNow > 60 { return tokens.access }

        if let refreshing { return try await refreshing.value.access }
        guard let refresh = tokens.refresh else { throw expire() }
        let task = Task { try await requestTokens(["grant_type": "refresh_token", "refresh_token": refresh]) }
        refreshing = task
        defer { refreshing = nil }
        do {
            let fresh = try await task.value
            store(fresh)
            return fresh.access
        } catch DiscordError.rejected(let code, _) where code == 400 || code == 401 {
            throw expire()
        }
    }

    private func expire() -> DiscordError {
        PrismStorage.signOut()
        return .sessionExpired
    }

    private func store(_ tokens: DiscordTokens) {
        PrismStorage.tokens = tokens
    }

    private func requestTokens(_ fields: [String: String]) async throws -> DiscordTokens {
        struct Reply: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Double
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var all = fields
        all["client_id"] = Self.clientID
        let form = all.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")

        let (data, status) = try await send("oauth2/token", method: "POST", body: Data(form.utf8),
                                            contentType: "application/x-www-form-urlencoded")
        guard status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw failure(status, data)
        }
        return DiscordTokens(access: reply.access_token, refresh: reply.refresh_token,
                             expiresAt: Date().addingTimeInterval(reply.expires_in))
    }

    // MARK: Transport

    private func send(_ path: String, method: String, token: String? = nil, body: Data? = nil,
                      contentType: String = "application/json") async throws -> (Data, Int) {
        var request = URLRequest(url: URL(string: "\(base)/\(path)")!)
        request.httpMethod = method
        request.timeoutInterval = 15
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func failure(_ status: Int, _ data: Data) -> DiscordError {
        let text = String(decoding: data.prefix(300), as: UTF8.self)
        return .rejected(status, text.isEmpty ? "no details" : text)
    }

    /// Saves a config as the current presence, then publishes it. Used by Shortcuts.
    static func commit(_ config: PresenceConfig) async throws {
        PrismStorage.saveConfig(config)
        NotificationCenter.default.post(name: .prismStoreChanged, object: nil)
        try await shared.publish(config)
        NotificationCenter.default.post(name: .prismStoreChanged, object: nil)
    }
}
