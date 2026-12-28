import Foundation
import Security

extension Notification.Name {
    /// Posted when Shortcuts changes stored data while the app process is alive.
    static let prismStoreChanged = Notification.Name("prism.storeChanged")
}

enum PrismStorage {
    static let session = "prism.discord.headlessSession"
    static let config = "prism.config.v2"
    static let presets = "prism.presets.v1"
    static let lastSync = "prism.lastSync"
    static let profileKey = "prism.discord.profile"
    static let keychainTokens = "prism.discord.tokens"
    static let oldKeychainToken = "prism.discord.accessToken"

    private static var defaults: UserDefaults { .standard }

    static var tokens: DiscordTokens? {
        get {
            guard let text = PrismKeychain.read(key: keychainTokens) else { return nil }
            return try? JSONDecoder().decode(DiscordTokens.self, from: Data(text.utf8))
        }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                PrismKeychain.delete(key: keychainTokens)
                return
            }
            PrismKeychain.save(key: keychainTokens, value: String(decoding: data, as: UTF8.self))
        }
    }

    /// Identifies the presence Discord is currently showing for us.
    static var sessionToken: String? {
        get { defaults.string(forKey: session) }
        set { defaults.set(newValue, forKey: session) }
    }

    /// Sessions Prism has replaced, kept until Discord confirms they are gone.
    static var staleSessions: [String] {
        get { defaults.stringArray(forKey: "prism.discord.staleSessions") ?? [] }
        set { defaults.set(Array(newValue.suffix(10)), forKey: "prism.discord.staleSessions") }
    }

    static var profile: DiscordProfile? {
        get { defaults.data(forKey: profileKey).flatMap { try? JSONDecoder().decode(DiscordProfile.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: profileKey) }
    }

    static var stayMinutes: Int {
        get { defaults.integer(forKey: "prism.stay.minutes") }
        set { defaults.set(newValue, forKey: "prism.stay.minutes") }
    }

    static var stayUntil: Date? {
        get { defaults.object(forKey: "prism.stay.until") as? Date }
        set { defaults.set(newValue, forKey: "prism.stay.until") }
    }

    /// Prism switched off entirely.
    static var disabled: Bool {
        get { defaults.bool(forKey: "prism.disabled") }
        set { defaults.set(newValue, forKey: "prism.disabled") }
    }

    static var paused: PausedStatus? {
        get { defaults.data(forKey: "prism.paused").flatMap { try? JSONDecoder().decode(PausedStatus.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "prism.paused") }
    }

    /// Why shortcuts should leave the status alone right now, if they should.
    static var holdReason: String? {
        if disabled { return "Prism is turned off." }
        return paused == nil ? nil : "Prism is paused."
    }

    static var siteDetection: Bool {
        get { defaults.bool(forKey: "prism.siteDetection") }
        set { defaults.set(newValue, forKey: "prism.siteDetection") }
    }

    /// The config last sent to Discord, which may differ from unsent edits.
    static var published: PresenceConfig? {
        get { defaults.data(forKey: "prism.published").flatMap { try? JSONDecoder().decode(PresenceConfig.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "prism.published") }
    }

    /// What Discord should be showing right now, if anything.
    static var showing: PresenceConfig? {
        sessionToken != nil && sessionIsLive ? published : nil
    }

    /// Counts statuses sent, so a late "clear" can tell it has been overtaken.
    static var generation: Int {
        get { defaults.integer(forKey: "prism.generation") }
        set { defaults.set(newValue, forKey: "prism.generation") }
    }

    /// A status that didn't reach Discord, and why.
    static var pending: PresenceConfig? {
        get { defaults.data(forKey: "prism.pending").flatMap { try? JSONDecoder().decode(PresenceConfig.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "prism.pending") }
    }

    static var syncIssue: String? {
        get { defaults.string(forKey: "prism.syncIssue") }
        set { defaults.set(newValue, forKey: "prism.syncIssue") }
    }

    /// Something worth mentioning about a status that did go through.
    static var notice: String? {
        get { defaults.string(forKey: "prism.notice") }
        set { defaults.set(newValue, forKey: "prism.notice") }
    }

    /// False until the server has been told to drop anything left from before.
    static var serverSwept: Bool {
        get { defaults.bool(forKey: "prism.serverSwept") }
        set { defaults.set(newValue, forKey: "prism.serverSwept") }
    }

    static var richApps: Bool {
        get { defaults.bool(forKey: "prism.richApps") }
        set { defaults.set(newValue, forKey: "prism.richApps") }
    }

    static var shortcutError: String? {
        get { defaults.string(forKey: "prism.shortcutError") }
        set { defaults.set(newValue, forKey: "prism.shortcutError") }
    }

    /// Marks that a status is being prepared, so slower, older ones give way.
    static func takeTicket() -> Int {
        generation += 1
        return generation
    }

    // MARK: Countdowns

    static var keepCountdowns: Bool {
        get { defaults.bool(forKey: "prism.keepCountdowns") }
        set { defaults.set(newValue, forKey: "prism.keepCountdowns") }
    }

    private static func countdownKey(_ config: PresenceConfig) -> String {
        "\(config.title.lowercased())|\(config.details.lowercased())"
    }

    /// With the setting on, a countdown carries on after other statuses have been shown.
    static func resumeCountdown(_ config: inout PresenceConfig, at now: Date = Date()) {
        guard keepCountdowns, config.timerMode == .countdown else { return }
        var saved = (defaults.dictionary(forKey: "prism.countdowns") as? [String: [Double]]) ?? [:]
        saved = saved.filter { $0.value.count == 2 && $0.value[0] + $0.value[1] > now.timeIntervalSince1970 }
        let key = countdownKey(config)
        if let entry = saved[key], Int(entry[1]) == config.countdownSeconds {
            config.timerStartedAt = Date(timeIntervalSince1970: entry[0])
        } else {
            let start = config.timerStartedAt ?? now
            config.timerStartedAt = start
            saved[key] = [start.timeIntervalSince1970, Double(config.countdownSeconds)]
        }
        defaults.set(saved, forKey: "prism.countdowns")
    }

    static func forgetCountdown(_ config: PresenceConfig) {
        var saved = (defaults.dictionary(forKey: "prism.countdowns") as? [String: [Double]]) ?? [:]
        saved[countdownKey(config)] = nil
        defaults.set(saved, forKey: "prism.countdowns")
    }

    // MARK: Rotation

    static var rotationOn: Bool {
        get { defaults.bool(forKey: "prism.rotation.on") }
        set { defaults.set(newValue, forKey: "prism.rotation.on") }
    }

    /// True while the server holds a list it is stepping through.
    static var serverRotating: Bool {
        get { defaults.bool(forKey: "prism.rotation.server") }
        set { defaults.set(newValue, forKey: "prism.rotation.server") }
    }

    static var rotationMinutes: Int {
        get { max(1, defaults.object(forKey: "prism.rotation.minutes") as? Int ?? 5) }
        set { defaults.set(min(max(newValue, 1), 1440), forKey: "prism.rotation.minutes") }
    }

    static var rotationPresets: [String] {
        get { defaults.stringArray(forKey: "prism.rotation.presets") ?? [] }
        set { defaults.set(newValue, forKey: "prism.rotation.presets") }
    }

    /// The chosen presets, in preset order. Ten at most.
    static var rotationItems: [PresenceConfig] {
        let chosen = Set(rotationPresets)
        return Array(loadPresets().filter { chosen.contains($0.id.uuidString) && !$0.config.isIdle }
            .map(\.config).prefix(10))
    }

    /// 2.6 had a "Dark app icons" switch in front of the styles. Without it on,
    /// icons stay light.
    static func migrateIconStyle() {
        guard !defaults.bool(forKey: "prism.iconMigrated") else { return }
        if !defaults.bool(forKey: "prism.darkIcons") {
            iconStyle = "light"
        } else if defaults.string(forKey: "prism.iconStyle") == nil {
            iconStyle = "adaptive"
        }
        defaults.set(true, forKey: "prism.iconMigrated")
    }

    /// Whether the icon last sent was the dark one.
    static var sentDarkIcon: Bool {
        get { defaults.bool(forKey: "prism.sentDarkIcon") }
        set { defaults.set(newValue, forKey: "prism.sentDarkIcon") }
    }

    /// The dot on the preview. Discord doesn't let Prism read the real one.

    static var stayKey: String? {
        get { defaults.string(forKey: "prism.stayKey") }
        set { defaults.set(newValue, forKey: "prism.stayKey") }
    }

    static var iconStyle: String {
        get { defaults.string(forKey: "prism.iconStyle") ?? "light" }
        set { defaults.set(newValue, forKey: "prism.iconStyle") }
    }

    /// What was showing before the current status.
    static var previous: PresenceConfig? {
        get { defaults.data(forKey: "prism.previous").flatMap { try? JSONDecoder().decode(PresenceConfig.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "prism.previous") }
    }

    // MARK: Recently picked

    static var recentApps: [AppInfo] {
        defaults.data(forKey: "prism.recent.apps").flatMap { try? JSONDecoder().decode([AppInfo].self, from: $0) } ?? []
    }

    static var recentGames: [Game] {
        defaults.data(forKey: "prism.recent.games").flatMap { try? JSONDecoder().decode([Game].self, from: $0) } ?? []
    }

    static func remember(_ app: AppInfo) {
        let list = [app] + recentApps.filter { $0.id != app.id }
        defaults.set(try? JSONEncoder().encode(Array(list.prefix(8))), forKey: "prism.recent.apps")
    }

    static func remember(_ game: Game) {
        let list = [game] + recentGames.filter { $0.id != game.id }
        defaults.set(try? JSONEncoder().encode(Array(list.prefix(8))), forKey: "prism.recent.games")
    }

    static var roundIcons: Bool {
        get { defaults.bool(forKey: "prism.roundIcons") }
        set { defaults.set(newValue, forKey: "prism.roundIcons") }
    }

    /// False once the session has had time to lapse, unless the server is renewing it.
    static var sessionIsLive: Bool {
        let recent = (defaults.object(forKey: lastSync) as? Date).map { Date().timeIntervalSince($0) < 20 * 60 } ?? false
        return recent || (stayUntil.map { $0 > Date() } ?? false)
    }

    // MARK: Shared video

    static var videoSharedAt: Date? {
        get { defaults.object(forKey: "prism.video.sharedAt") as? Date }
        set { defaults.set(newValue, forKey: "prism.video.sharedAt") }
    }

    /// Keeps a shared video until it would have finished (an hour if its length is unknown).
    static func rememberVideo(_ video: PresenceConfig, at now: Date = Date()) {
        let length = video.timerMode == .countdown ? TimeInterval(video.countdownSeconds) : 3600
        defaults.set(try? JSONEncoder().encode(video), forKey: "prism.video")
        defaults.set((video.timerStartedAt ?? now).addingTimeInterval(length), forKey: "prism.video.until")
    }

    static func currentVideo(at now: Date = Date()) -> PresenceConfig? {
        guard let until = defaults.object(forKey: "prism.video.until") as? Date, until > now,
              let data = defaults.data(forKey: "prism.video") else { return nil }
        return try? JSONDecoder().decode(PresenceConfig.self, from: data)
    }

    static func forgetVideo() {
        defaults.removeObject(forKey: "prism.video")
        defaults.removeObject(forKey: "prism.video.until")
    }

    /// The last few things sent to Discord, newest first. Shown in Settings.
    static var activityLog: [String] {
        defaults.stringArray(forKey: "prism.log") ?? []
    }

    static func log(_ event: String) {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium)
        defaults.set(Array((["\(time)  \(event)"] + activityLog).prefix(200)), forKey: "prism.log")
    }

    static func clearLog() {
        defaults.removeObject(forKey: "prism.log")
    }

    static func markSynced() {
        defaults.set(Date(), forKey: lastSync)
    }

    static func signOut() {
        tokens = nil
        sessionToken = nil
        staleSessions = []
        profile = nil
        published = nil
        previous = nil
        stayUntil = nil
        stayKey = nil
        pending = nil
        syncIssue = nil
        notice = nil
        serverSwept = false
        serverRotating = false
        rotationOn = false
        shortcutError = nil
        forgetVideo()
    }

    static func loadConfig() -> PresenceConfig {
        if let data = defaults.data(forKey: config),
           var decoded = try? JSONDecoder().decode(PresenceConfig.self, from: data) {
            Device.localize(&decoded)
            return decoded
        }
        return legacyConfig()
    }

    static func saveConfig(_ value: PresenceConfig) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: config)
        }
    }

    /// Reads the per-field keys written by Prism 1.0.
    private static func legacyConfig() -> PresenceConfig {
        var value = PresenceConfig()
        value.title = defaults.string(forKey: "prism.activityTitle") ?? "Prism"
        value.activityType = PrismActivityType(rawValue: defaults.string(forKey: "prism.activityType") ?? "") ?? .playing
        value.details = defaults.string(forKey: "prism.activityDetails") ?? "Online on iOS"
        value.state = defaults.string(forKey: "prism.activityState") ?? "Active"
        value.largeImage = defaults.string(forKey: "prism.largeImage") ?? ""
        value.largeImageText = defaults.string(forKey: "prism.largeImageText") ?? ""
        value.smallImage = defaults.string(forKey: "prism.smallImage") ?? ""
        value.smallImageText = defaults.string(forKey: "prism.smallImageText") ?? ""
        let elapsed = defaults.object(forKey: "prism.showElapsedTimer") as? Bool ?? true
        value.timerMode = elapsed ? .elapsed : .off
        return value
    }

    static func loadPresets() -> [PresencePreset] {
        guard let data = defaults.data(forKey: presets) else {
            // First launch: persist the starters so their IDs stay stable for Shortcuts.
            let starters = PresencePreset.starter()
            savePresets(starters)
            return starters
        }
        var saved = (try? JSONDecoder().decode([PresencePreset].self, from: data)) ?? []
        for index in saved.indices { Device.localize(&saved[index].config) }
        return saved
    }

    static func savePresets(_ value: [PresencePreset]) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: presets)
        }
    }

    static func preset(named name: String) -> PresencePreset? {
        let wanted = name.trimmed.lowercased()
        return loadPresets().first { $0.name.trimmed.lowercased() == wanted }
    }
}

enum PrismKeychain {
    private static func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
    }

    static func save(key: String, value: String) {
        SecItemDelete(query(key) as CFDictionary)
        var add = query(key)
        add[kSecValueData as String] = Data(value.utf8)
        // Readable while the phone is locked, so automations can still sync.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read(key: String) -> String? {
        var search = query(key)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
