import Foundation

/// Builds the status for an app, the same way for Shortcuts and "Find an app".
enum AppStatus {
    /// Built-in details for well-known apps, used when "Built-in rich app details" is on.
    static let rich: [String: (type: PrismActivityType, details: String)] = [
        "youtube": (.watching, "Watching videos"), "tiktok": (.watching, "Scrolling videos"),
        "safari": (.playing, "Browsing the web"), "chrome": (.playing, "Browsing the web"),
        "spotify": (.listening, "Listening to music"), "music": (.listening, "Listening to music"),
        "apple music": (.listening, "Listening to music"),
        "netflix": (.watching, "Watching a show"), "disney+": (.watching, "Watching a show"),
        "hulu": (.watching, "Watching a show"), "prime video": (.watching, "Watching a show"),
        "tv": (.watching, "Watching a show"), "paramount+": (.watching, "Watching a show"),
        "instagram": (.playing, "Scrolling the feed"), "notes": (.playing, "Taking notes"),
        "app store": (.playing, "Browsing apps"),
        "claude": (.playing, "Chatting with AI"), "chatgpt": (.playing, "Chatting with AI"),
        "gemini": (.playing, "Chatting with AI"),
        "roblox": (.playing, "In a game"), "minecraft": (.playing, "In a game"),
        "fortnite": (.playing, "In a game"), "minion rush": (.playing, "In a game")
    ]

    static func isSafari(_ config: PresenceConfig) -> Bool {
        [config.title, config.sourceApp ?? ""].contains { $0.trimmed.lowercased() == "safari" }
    }

    /// Rich details first (if on), then the user's preset for the app, then just name and icon.
    static func config(named name: String, found: AppInfo?, preset: PresencePreset?, useRich: Bool) -> PresenceConfig {
        let title = name.trimmed
        var config: PresenceConfig
        if useRich, let entry = rich[title.lowercased()] {
            config = PresenceConfig()
            config.title = title
            config.activityType = entry.type
            config.details = entry.details
            config.state = Device.onText
            config.largeImageText = title
        } else if let preset {
            config = preset.config
            if ["", "prism"].contains(config.title.trimmed.lowercased()) { config.title = title }
        } else {
            config = PresenceConfig()
            if let found { AppCatalog.use(found, in: &config) }
            config.title = title
            config.largeImageText = title
        }
        if config.largeImage.trimmed.isEmpty, let found { config.largeImage = found.iconURL }
        config.sourceApp = title
        config.timerStartedAt = nil
        return config
    }
}
