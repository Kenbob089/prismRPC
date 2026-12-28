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
    case rateLimited(TimeInterval)
    case held(String)

    var errorDescription: String? {
        switch self {
        case .held(let why):
            return why
        case .notSignedIn:
            return "Open Prism and connect your Discord account first."
        case .sessionExpired:
            return "Your Discord sign-in expired. Open Prism and reconnect."
        case .rejected(let code, let message):
            return "Discord didn't accept that (HTTP \(code): \(message))."
        case .rateLimited(let wait):
            let seconds = max(1, Int(wait.rounded(.up)))
            let when = seconds < 90 ? "\(seconds) seconds" : "\((seconds + 59) / 60) minutes"
            return "Discord is busy right now. Try again in about \(when)."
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
    var username: String?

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
        let id: String
        let size: PartySize
    }

    /// Headless sessions want an object here, not the usual pair of numbers. Its
    /// key names aren't documented, so both common spellings are sent.
    struct PartySize: Encodable, Equatable {
        let current: Int
        let max: Int
        let current_size: Int
        let max_size: Int

        init(_ current: Int, _ max: Int) {
            self.current = current
            self.max = max
            current_size = current
            max_size = max
        }
    }
    struct Button: Encodable, Equatable {
        var label: String
        var url: String
    }

    var name: String
    var type: Int
    var application_id: String
    var platform: String
    var url: String?
    var details: String?
    var state: String?
    var timestamps: Timestamps?
    var assets: Assets?
    var party: Party?
    var buttons: [Button]?
    /// What the members list names the status by: 0 the name, 1 state, 2 details.
    var status_display_type: Int?

    /// `assetIDs` maps the app's uploaded art names to their Discord IDs.
    init(_ config: PresenceConfig, applicationID: String, assetIDs: [String: String], now: Date = Date()) {
        var safe = config
        safe.normalize()

        func text(_ value: String) -> String? {
            // Discord counts UTF-16 units, so emoji use two.
            var trimmed = value.trimmed
            while trimmed.utf16.count > 128 { trimmed.removeLast() }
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
        case .streaming:
            type = 1
            url = StreamLink.normalized(safe.streamURL)
        case .listening: type = 2
        case .watching: type = 3
        case .competing: type = 5
        }
        application_id = applicationID
        platform = safe.platform
        details = text(safe.details)
        state = text(safe.state)
        if safe.statusDisplay == "state", state != nil { status_display_type = 1 }
        if safe.statusDisplay == "details", details != nil { status_display_type = 2 }

        if safe.timerMode == .clock {
            // Counting from that zone's midnight makes the elapsed time read as the time of day.
            timestamps = Timestamps(start: "\((Int(now.timeIntervalSince1970) - safe.clockSeconds(at: now)) * 1000)")
        } else if safe.timerMode != .off {
            let start = Int((safe.timerStartedAt ?? now).timeIntervalSince1970)
            let end = safe.timerMode == .countdown ? start + safe.countdownSeconds : nil
            timestamps = Timestamps(start: "\(start * 1000)", end: end.map { "\($0 * 1000)" })
        }

        let art = Assets(large_image: image(safe.largeImage), large_text: text(safe.largeImageText),
                         small_image: image(safe.smallImage), small_text: text(safe.smallImageText))
        if art.large_image != nil || art.small_image != nil { assets = art }

        if safe.partyEnabled {
            party = Party(id: "prism-party", size: PartySize(safe.partyCurrent, safe.partyMax))
        }

        let links = safe.buttons.filter(\.isValid).prefix(PresenceConfig.maxButtons)
        if !links.isEmpty {
            buttons = links.map { Button(label: String($0.label.trimmed.prefix(32)), url: $0.url.trimmed) }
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
    private var delivered = 0
    private var sending = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// One delivery at a time, so two can't open two sessions and show the older one.
    private func lock() async {
        if !sending {
            sending = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func unlock() {
        if waiting.isEmpty {
            sending = false
        } else {
            waiting.removeFirst().resume()
        }
    }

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

    /// Ends Prism's access, so nothing holding a copy of it can keep sending.
    func revoke() async {
        guard let refresh = PrismStorage.tokens?.refresh else { return }
        let form = "token=\(refresh)&token_type_hint=refresh_token&client_id=\(Self.clientID)"
        _ = try? await send("oauth2/token/revoke", method: "POST", body: Data(form.utf8),
                            contentType: "application/x-www-form-urlencoded")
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
        PrismStorage.profile = DiscordProfile(id: user.id, name: user.global_name ?? user.username, avatar: user.avatar,
                                             username: user.username)
    }

    // MARK: Presence

    /// Shows the config on the user's profile, or removes it when idle.
    /// A renewal re-sends what is there, so it never counts as a newer status.
    func publish(_ config: PresenceConfig, renewal: Bool = false, rotating: Bool = false) async throws {
        // Anything newer than the rotation ends it.
        if !renewal && !rotating { PrismStorage.rotationOn = false }
        if !config.isIdle {
            if PrismStorage.disabled { throw DiscordError.held("Prism is turned off.") }
            if renewal && PrismStorage.paused != nil { return }
            // Sending something yourself ends a pause.
            if !renewal { PrismStorage.paused = nil }
        }
        if !renewal { PrismStorage.generation += 1 }
        if config.isIdle {
            // Ask the server too, so nothing it holds brings the status back.
            try await clear(everywhere: true)
            return
        }
        let generation = PrismStorage.generation
        var config = config
        config.normalize()
        if config.timerMode != .off && config.timerStartedAt == nil { config.restartTimer() }
        await lock()
        defer { unlock() }
        guard generation == PrismStorage.generation else {
            PrismStorage.log("Skipped \(config.title): a newer status was sent")
            return
        }
        do {
            try await deliver(config, generation: generation, renewal: renewal)
        } catch {
            // Remember what didn't go through, so the app can say so and try again.
            if generation == PrismStorage.generation {
                PrismStorage.pending = config
                PrismStorage.syncIssue = error.localizedDescription
                PrismStorage.log("Error: \(config.title) not synced. \(error.localizedDescription)")
            }
            throw error
        }
    }

    private func deliver(_ config: PresenceConfig, generation: Int, renewal: Bool) async throws {
        let minutes = PrismStorage.stayMinutes
        // Website detection needs the server's copy of the sign-in to last too.
        let held = PrismStorage.siteDetection ? max(minutes, 1440) : minutes
        var token = try await accessToken()
        // The server can only renew for as long as the token it holds is valid.
        let wanted = min(TimeInterval(held * 60 + 600), 6 * 24 * 3600)
        if held > 0, let expiry = PrismStorage.tokens?.expiresAt, expiry.timeIntervalSinceNow < wanted {
            token = try await accessToken(forceRefresh: true)
        }
        var sending = config
        Device.localize(&sending)
        if sending.activityType == .streaming { await StreamLink.fill(&sending, replacing: false) }
        sending.largeImage = await Self.styledIcon(sending)
        let owner = config.applicationID.isEmpty ? Self.clientID : config.applicationID
        var activity = DiscordActivity(sending, applicationID: owner, assetIDs: await assetIDs(for: sending))

        // Something newer was sent while we were getting ready.
        guard generation == PrismStorage.generation else { return }

        // What Prism sends takes priority. Any new status stops whatever the server
        // is re-sending, even if this device doesn't think it holds anything.
        let changed = config != PrismStorage.published
        var serverNote: String?
        // Turning Stay online off also removes what the server was holding.
        var removed = false
        if !renewal || changed || !PrismStorage.serverSwept || (minutes == 0 && PrismStorage.stayUntil != nil) {
            let mayHold = minutes > 0 || PrismStorage.stayUntil != nil
            do {
                removed = try await StayOnline.stop(token: token, keepStatus: false)
                PrismStorage.serverSwept = true
            } catch {
                if mayHold { serverNote = error.localizedDescription }
                PrismStorage.log("Error: \(error.localizedDescription)")
            }
            guard generation == PrismStorage.generation else { return }
        }

        let previous = PrismStorage.sessionToken
        // A new status gets a new session. The old one is deleted afterwards, which
        // also tells the server (if it still has it) that it has been replaced.
        // Only an unchanged, live status is updated in place.
        var session = !changed && !removed && PrismStorage.sessionIsLive ? previous : nil
        var note: String?
        if activity.type == 1, StreamLink.source(config.streamURL) == nil {
            note = "Discord only shows Streaming with a Twitch or YouTube link, so this may show as Playing."
        }

        var (data, status) = try await postSession(activity, session: session, token: token)
        if status == 401 {
            token = try await accessToken(forceRefresh: true)
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        if (status == 400 || status == 404), session != nil {
            // The old session has probably expired. Start a new one.
            let fresh = try await postSession(activity, session: nil, token: token)
            // If a new one is refused too, the status is the problem, not the session.
            if !(status == 400 && fresh.1 == 400) {
                session = nil
                (data, status) = fresh
            }
        }
        // If Discord refuses part of the status, send the rest rather than nothing.
        // Its error names the part; if it names none, parts are dropped in turn.
        func refused(_ field: String) -> Bool {
            let text = String(decoding: data, as: UTF8.self)
            let known = ["party", "url", "type", "application_id", "buttons", "assets", "platform",
                         "status_display_type"]
            return text.contains("\"\(field)\"") || !known.contains { text.contains("\"\($0)\"") }
        }
        var partyRefused = false
        if status == 400, activity.status_display_type != nil, refused("status_display_type") {
            PrismStorage.log("Error: Discord refused the members list choice: \(Self.body(data))")
            activity.status_display_type = nil
            note = "Discord didn't accept the members list choice, so it shows the title."
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        if status == 400, activity.party != nil, refused("party") {
            partyRefused = true
            PrismStorage.log("Error: Discord refused the party size: \(Self.body(data))")
            activity.showPartyInState()
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        if status == 400, activity.type == 1, refused("url") || refused("type") {
            PrismStorage.log("Error: Discord refused streaming: \(Self.body(data))")
            activity.type = 0
            activity.url = nil
            note = "Discord wouldn't accept Streaming from Prism, so it shows as Playing."
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        if status == 400 || status == 403, activity.application_id != Self.clientID,
           status == 403 || refused("application_id") {
            PrismStorage.log("Error: Discord refused the game: \(Self.body(data))")
            activity.application_id = Self.clientID
            note = "Discord wouldn't post as that game, so it shows under Prism with the game's name."
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        if status == 400, activity.buttons != nil, refused("buttons") {
            PrismStorage.log("Error: Discord refused: \(Self.body(data))")
            activity.buttons = nil
            note = "Discord didn't accept the button, so the status was sent without it."
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        if status == 400, activity.assets != nil, refused("assets") {
            PrismStorage.log("Error: Discord refused: \(Self.body(data))")
            activity.assets = nil
            note = "Discord didn't accept the images, so the status was sent without them."
            (data, status) = try await postSession(activity, session: session, token: token)
        }
        guard (200...299).contains(status) else {
            PrismStorage.log("Error: HTTP \(status): \(Self.body(data))")
            throw failure(status, data)
        }

        struct Reply: Decodable { let token: String }
        var current = (try? JSONDecoder().decode(Reply.self, from: data))?.token ?? session
        // Discord echoes what it kept. Make up for anything it quietly dropped.
        let kept = Self.echo(data)
        if let kept, activity.party != nil,
           (kept["party"] as? [String: Any])?["size"] == nil {
            PrismStorage.log("Discord dropped the party size, so it's written into the state")
            partyRefused = true
            activity.showPartyInState()
            let again = try await postSession(activity, session: current, token: token)
            if (200...299).contains(again.1) {
                current = (try? JSONDecoder().decode(Reply.self, from: again.0))?.token ?? current
            }
        }
        if let kept, activity.status_display_type != nil, kept["status_display_type"] == nil {
            PrismStorage.log("Discord's reply doesn't mention the members list choice")
        }
        if let kept, activity.type == 1, (kept["type"] as? Int) != 1 || kept["url"] == nil {
            PrismStorage.log("Discord changed the streaming status: type \(kept["type"] as? Int ?? -1)")
        }
        // A newer status finished while this one was still on its way.
        guard generation >= delivered else {
            if let current, current != PrismStorage.sessionToken, current != session {
                PrismStorage.staleSessions.append(current)
            }
            await deleteStale(token: token)
            return
        }
        delivered = generation
        PrismStorage.sessionToken = current
        if let old = PrismStorage.published, !old.isSameStatus(as: config) { PrismStorage.previous = old }
        PrismStorage.published = config
        PrismStorage.pending = nil
        PrismStorage.syncIssue = nil
        PrismStorage.notice = note ?? serverNote.map { "Sent to Discord. " + $0 }
        PrismStorage.shortcutError = nil
        PrismStorage.markSynced()
        PrismStorage.log("Sent \(config.title)")

        // Don't leave a replaced session showing beside the new one. One that was
        // just updated in place is never deleted, even if Discord renamed it.
        PrismStorage.staleSessions.removeAll { $0 == current || $0 == session }
        if let previous, previous != current, previous != session { PrismStorage.staleSessions.append(previous) }
        await deleteStale(token: token)

        // The status is already on Discord, so a server problem is only a note.
        do {
            if minutes > 0, !config.isIdle, let current {
                var rotation: [DiscordActivity] = []
                var clocks: [Bool] = []
                if PrismStorage.rotationOn {
                    let shownDark = PrismStorage.sentDarkIcon
                    defer { PrismStorage.sentDarkIcon = shownDark }
                    for var item in PrismStorage.rotationItems {
                        item.restartTimer()
                        Device.localize(&item)
                        if item.activityType == .streaming { await StreamLink.fill(&item, replacing: false) }
                        item.largeImage = await Self.styledIcon(item)
                        let owner = item.applicationID.isEmpty ? Self.clientID : item.applicationID
                        var turn = DiscordActivity(item, applicationID: owner, assetIDs: await assetIDs(for: item))
                        if partyRefused { turn.showPartyInState() }
                        rotation.append(turn)
                        clocks.append(item.timerMode == .clock)
                    }
                }
                try await StayOnline.start(activity, session: current, token: token, minutes: minutes,
                                           rotation: rotation, interval: PrismStorage.rotationMinutes * 60,
                                           clock: config.timerMode == .clock, clocks: clocks)
            } else if PrismStorage.stayUntil != nil {
                try await StayOnline.stop(token: token, keepStatus: true)
            }
        } catch {
            PrismStorage.notice = "Sent to Discord. " + error.localizedDescription
            PrismStorage.log("Error: \(error.localizedDescription)")
        }
        await watchSites(activity, session: current, showing: config, token: token)
    }

    // MARK: Website detection

    /// Keeps the server up to date while website detection is on.
    private func watchSites(_ activity: DiscordActivity?, session: String?, showing: PresenceConfig?,
                            token: String) async {
        guard PrismStorage.siteDetection else { return }
        do {
            // Turned off or paused: websites stay off the profile too.
            if PrismStorage.holdReason != nil {
                try await StayOnline.unwatch(token: token)
                return
            }
            let icon = await Self.safariIcon(showing.flatMap { AppStatus.isSafari($0) ? $0 : nil })
            try await StayOnline.watch(activity, session: session, icon: icon, token: token)
        } catch {
            PrismStorage.log("Error: website detection. \(error.localizedDescription)")
        }
    }

    /// Applies a change to the Website detection switch.
    func setSiteDetection(_ on: Bool) async throws {
        PrismStorage.siteDetection = on
        if !on {
            try await StayOnline.unwatch(token: try await accessToken())
        } else if PrismStorage.holdReason != nil {
            return
        } else if PrismStorage.showing != nil {
            try await renew()
        } else {
            let token = try await accessToken()
            try await StayOnline.watch(nil, session: nil, icon: await Self.safariIcon(nil), token: token)
        }
    }

    /// Signing out: the server forgets the sign-in it kept for websites.
    func stopWatching() async {
        guard PrismStorage.siteDetection || PrismStorage.stayKey != nil,
              let token = try? await accessToken() else { return }
        try? await StayOnline.unwatch(token: token)
    }

    /// Re-sends what should be showing: a status that failed, or else the current one.
    func renew() async throws {
        guard PrismStorage.holdReason == nil else { return }
        guard var shown = PrismStorage.pending ?? PrismStorage.published else { return }
        // Discord hides a countdown that has ended, so don't send it again.
        if shown.isCountdownExpired() {
            PrismStorage.pending = nil
            PrismStorage.syncIssue = nil
            return
        }
        if shown.timerStartedAt == nil { shown.ensureTimerRunning() }
        try await publish(shown, renewal: true)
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

    /// `everywhere` also asks the server, even if Prism thinks it holds nothing.
    func clear(everywhere: Bool = false) async throws {
        PrismStorage.paused = nil
        try await takeDown(everywhere: everywhere)
    }

    /// Takes the status off Discord, keeping it to be resumed later.
    func pause() async throws {
        guard PrismStorage.holdReason == nil else { return }
        var shown = PrismStorage.pending ?? PrismStorage.published
        if shown?.isIdle == true || shown?.isCountdownExpired() == true { shown = nil }
        PrismStorage.generation += 1
        PrismStorage.paused = PausedStatus(config: shown, at: Date())
        try await takeDown(everywhere: true)
    }

    /// Brings back the paused status. Its timer carries on from where it stopped.
    func resume() async throws {
        guard !PrismStorage.disabled, let paused = PrismStorage.paused else { return }
        PrismStorage.paused = nil
        guard var config = paused.config else {
            if PrismStorage.siteDetection { try await setSiteDetection(true) }
            return
        }
        if config.timerMode != .clock, let start = config.timerStartedAt {
            config.timerStartedAt = start.addingTimeInterval(Date().timeIntervalSince(paused.at))
        }
        PrismStorage.saveConfig(config)
        do {
            try await publish(config)
        } catch {
            // Still paused, so Resume can be tried again.
            PrismStorage.paused = paused
            PrismStorage.pending = nil
            throw error
        }
    }

    /// Off takes the status down and stops every shortcut from sending another.
    func setEnabled(_ on: Bool) async throws {
        PrismStorage.disabled = !on
        PrismStorage.paused = nil
        PrismStorage.generation += 1
        guard PrismStorage.tokens != nil else { return }
        if on {
            if PrismStorage.siteDetection { try await setSiteDetection(true) }
        } else {
            try await takeDown(everywhere: true)
        }
    }

    private func takeDown(everywhere: Bool) async throws {
        PrismStorage.rotationOn = false
        let generation = PrismStorage.generation
        await lock()
        defer { unlock() }
        do {
            try await remove(generation: generation, everywhere: everywhere)
            if generation == PrismStorage.generation, PrismStorage.siteDetection, let token = try? await accessToken() {
                await watchSites(nil, session: nil, showing: nil, token: token)
            }
        } catch {
            if generation == PrismStorage.generation {
                PrismStorage.pending = .idle
                PrismStorage.syncIssue = error.localizedDescription
            }
            throw error
        }
        if generation == PrismStorage.generation {
            PrismStorage.pending = nil
            PrismStorage.syncIssue = nil
            PrismStorage.notice = nil
        }
    }

    private func remove(generation: Int, everywhere: Bool) async throws {
        // Stop renewals first, or the server would bring the status back.
        // If the server can't be reached, still clear Discord, then report it.
        var serverError: Error?
        if PrismStorage.tokens != nil {
            let mayHold = everywhere || PrismStorage.stayMinutes > 0 || PrismStorage.stayUntil != nil
            do {
                try await StayOnline.stop(token: try await accessToken(), keepStatus: false)
            } catch {
                if mayHold { serverError = error }
                PrismStorage.log("Error: \(error.localizedDescription)")
            }
        }
        // A newer status may have been sent while we waited on the server.
        guard generation == PrismStorage.generation else { return }
        if let shown = PrismStorage.published { PrismStorage.previous = shown }
        PrismStorage.published = nil
        if let session = PrismStorage.sessionToken {
            PrismStorage.staleSessions.append(session)
            PrismStorage.sessionToken = nil
        }
        guard !PrismStorage.staleSessions.isEmpty else {
            if let serverError { throw serverError }
            return
        }
        try await deleteStale(token: try await accessToken(), reporting: true)
        PrismStorage.log("Cleared")
        PrismStorage.markSynced()
        if let serverError { throw serverError }
    }

    /// The large image with the iOS icon options applied. Only iOS statuses have them.
    private static func styledIcon(_ config: PresenceConfig) async -> String {
        let raw = config.largeImage
        guard config.platform == "ios" else { return raw }
        let rounded = config.roundIcon ?? PrismStorage.roundIcons
        PrismStorage.sentDarkIcon = false
        #if canImport(UIKit)
        if let dark = await IconStyler.dark(raw, rounded: rounded) {
            PrismStorage.sentDarkIcon = true
            return dark
        }
        #endif
        return rounded ? await IconShape.rounded(raw) : raw
    }

    /// Safari's picture for website statuses, in the chosen icon style.
    private static func safariIcon(_ showing: PresenceConfig?) async -> String? {
        var look = PresenceConfig()
        look.platform = "ios"
        look.roundIcon = showing?.roundIcon
        look.largeImage = showing?.largeImage ?? ""
        if !look.largeImage.hasPrefix("https://") {
            look.largeImage = await AppCatalog.lookup("Safari")?.iconURL ?? ""
        }
        guard look.largeImage.hasPrefix("https://") else { return nil }
        // Only the main status decides whether icons need redoing.
        let shownDark = PrismStorage.sentDarkIcon
        defer { PrismStorage.sentDarkIcon = shownDark }
        return await styledIcon(look)
    }

    /// The address that connects Safari's extension to this account.
    func safariConnectURL() async throws -> URL {
        if let why = PrismStorage.holdReason { throw DiscordError.held(why + " Turn it back on first.") }
        try await setSiteDetection(true)
        return try StayOnline.connectPage()
    }

    // MARK: Images

    struct UploadFailed: LocalizedError {
        let status: Int
        var errorDescription: String? {
            status == 413 ? "That picture is too large." : "Couldn't upload the picture (server HTTP \(status))."
        }
    }

    /// Stores a picture on the Prism server, because Discord can only show web links.
    func upload(_ image: Data, type: String, kind: String) async throws -> String {
        struct Reply: Decodable { let path: String }
        var request = URLRequest(url: URL(string: "\(StayOnline.server)/img?kind=\(kind)")!)
        request.httpMethod = "PUT"
        request.timeoutInterval = 40
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.httpBody = image
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw UploadFailed(status: status)
        }
        return StayOnline.server + reply.path
    }

    /// The activity as Discord stored it, when the reply includes one.
    private static func echo(_ data: Data) -> [String: Any]? {
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (reply?["activities"] as? [[String: Any]])?.first
    }

    /// What the Stay online server last did, for the logs screen.
    func serverReport() async -> [String] {
        guard PrismStorage.tokens != nil, let token = try? await accessToken() else { return [] }
        return await StayOnline.report(token: token)
    }

    private func deleteStale(token: String) async {
        try? await deleteStale(token: token, reporting: false)
    }

    /// Deletes every replaced session. One that fails stays listed for next time.
    private func deleteStale(token: String, reporting: Bool) async throws {
        var failed: Error?
        for session in PrismStorage.staleSessions {
            do {
                let body = try JSONSerialization.data(withJSONObject: ["token": session])
                let (data, status) = try await send("users/@me/headless-sessions/delete", method: "POST",
                                                    token: token, body: body)
                // 400 and 404 mean it is already gone.
                guard (200...299).contains(status) || status == 400 || status == 404 else { throw failure(status, data) }
                PrismStorage.staleSessions.removeAll { $0 == session }
            } catch {
                failed = error
            }
        }
        if reporting, let failed { throw failed }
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
        for attempt in 0... {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            guard http?.statusCode == 429 else { return (data, http?.statusCode ?? 0) }
            let wait = Self.retryAfter(data, header: http?.value(forHTTPHeaderField: "Retry-After"))
            // A short wait is worth sitting through; a long one is reported.
            guard attempt == 0, wait <= 15 else { throw DiscordError.rateLimited(wait) }
            try await Task.sleep(nanoseconds: UInt64(max(wait, 0.5) * 1_000_000_000))
        }
        throw DiscordError.rateLimited(5)
    }

    static func retryAfter(_ data: Data, header: String?) -> TimeInterval {
        struct Limit: Decodable { let retry_after: Double }
        let wait = (try? JSONDecoder().decode(Limit.self, from: data))?.retry_after
            ?? header.flatMap { Double($0) } ?? 5
        return min(max(wait, 0), 86_400)
    }

    private static func body(_ data: Data) -> String {
        String(decoding: data.prefix(300), as: UTF8.self)
    }

    private func failure(_ status: Int, _ data: Data) -> DiscordError {
        struct Reply: Decodable {
            let message: String?
            let error_description: String?
        }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        return .rejected(status, reply?.message ?? reply?.error_description ?? "no details")
    }

    /// Saves a config as the current presence, then publishes it. Used by Shortcuts.
    static func commit(_ config: PresenceConfig) async throws {
        var config = config
        config.ensureTimerRunning()
        PrismStorage.resumeCountdown(&config)
        PrismStorage.saveConfig(config)
        NotificationCenter.default.post(name: .prismStoreChanged, object: nil)
        defer { NotificationCenter.default.post(name: .prismStoreChanged, object: nil) }
        try await shared.publish(config)
    }

    /// Puts a shared YouTube link on the profile. `timestamp` overrides the link's time.
    @discardableResult
    static func shareYouTube(_ link: String, timestamp: String? = nil) async throws -> YouTube.Video {
        guard let found = YouTube.link(in: link) else { throw YouTube.BadLink() }
        // Say a newer status is coming, so a "closed" automation leaves it alone.
        PrismStorage.generation += 1
        PrismStorage.videoSharedAt = Date()
        let video = try await YouTube.video(id: found.id)
        let watched = timestamp.flatMap { YouTube.timestamp($0) } ?? found.start
        let icon = await AppCatalog.lookup("YouTube")?.iconURL
        let config = YouTube.config(for: video, watched: watched, appIcon: icon)
        PrismStorage.rememberVideo(config)
        // Sharing again says where you are now, so an older countdown doesn't apply.
        PrismStorage.forgetCountdown(config)
        try await commit(config)
        return video
    }
}

extension DiscordActivity {
    /// The fallback for party size: "(2 of 5)" as part of the state line.
    mutating func showPartyInState() {
        guard let size = party?.size else { return }
        let suffix = "(\(size.current) of \(size.max))"
        // The state line, suffix included, can be 128 long at most.
        var text = state ?? ""
        while text.utf16.count + suffix.utf16.count + 1 > 128 { text.removeLast() }
        state = text.isEmpty ? suffix : "\(text) \(suffix)"
        party = nil
    }
}
