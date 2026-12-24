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

    /// The config last sent to Discord, which may differ from unsent edits.
    static var published: PresenceConfig? {
        get { defaults.data(forKey: "prism.published").flatMap { try? JSONDecoder().decode(PresenceConfig.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "prism.published") }
    }

    /// What Discord should be showing right now, if anything.
    static var showing: PresenceConfig? {
        guard sessionToken != nil else { return nil }
        let recent = (defaults.object(forKey: lastSync) as? Date).map { Date().timeIntervalSince($0) < 20 * 60 } ?? false
        let held = stayUntil.map { $0 > Date() } ?? false
        return recent || held ? published : nil
    }

    /// Counts statuses sent, so a late "clear" can tell it has been overtaken.
    static var generation: Int {
        get { defaults.integer(forKey: "prism.generation") }
        set { defaults.set(newValue, forKey: "prism.generation") }
    }

    /// The last few things sent to Discord, newest first. Shown in Settings.
    static var activityLog: [String] {
        defaults.stringArray(forKey: "prism.log") ?? []
    }

    static func log(_ event: String) {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        defaults.set(Array((["\(time)  \(event)"] + activityLog).prefix(30)), forKey: "prism.log")
    }

    static func markSynced() {
        defaults.set(Date(), forKey: lastSync)
    }

    static func signOut() {
        tokens = nil
        sessionToken = nil
        profile = nil
        published = nil
        stayUntil = nil
    }

    static func loadConfig() -> PresenceConfig {
        if let data = defaults.data(forKey: config),
           let decoded = try? JSONDecoder().decode(PresenceConfig.self, from: data) {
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
        return (try? JSONDecoder().decode([PresencePreset].self, from: data)) ?? []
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
