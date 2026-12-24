import AppIntents
import Foundation

enum IntentActivityType: String, AppEnum {
    case playing = "Playing"
    case listening = "Listening"
    case watching = "Watching"
    case competing = "Competing"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Activity Type"

    static var caseDisplayRepresentations: [IntentActivityType: DisplayRepresentation] = [
        .playing: "Playing",
        .listening: "Listening",
        .watching: "Watching",
        .competing: "Competing"
    ]
}

enum IntentTimerMode: String, AppEnum {
    case off = "none"
    case elapsed = "elapsed"
    case countdown = "countdown"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Timer Mode"

    static var caseDisplayRepresentations: [IntentTimerMode: DisplayRepresentation] = [
        .off: "None",
        .elapsed: "Elapsed",
        .countdown: "Countdown"
    ]
}

struct PresetEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Preset"
    static var defaultQuery = PresetQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(_ preset: PresencePreset) {
        id = preset.id.uuidString
        name = preset.name
    }
}

struct PresetQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PresetEntity] {
        PrismStorage.loadPresets()
            .filter { identifiers.contains($0.id.uuidString) }
            .map { PresetEntity($0) }
    }

    func entities(matching string: String) async throws -> [PresetEntity] {
        PrismStorage.loadPresets()
            .filter { $0.name.localizedCaseInsensitiveContains(string) }
            .map { PresetEntity($0) }
    }

    func suggestedEntities() async throws -> [PresetEntity] {
        PrismStorage.loadPresets().map { PresetEntity($0) }
    }
}

extension DiscordError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "\(errorDescription ?? "Sync failed.")"
    }
}

enum PresetIntentError: Error, CustomLocalizedStringResourceConvertible {
    case missing

    var localizedStringResource: LocalizedStringResource {
        "That preset no longer exists in Prism."
    }
}

struct LoadPresetIntent: AppIntent {
    static var title: LocalizedStringResource = "Load Prism Preset"
    static var description = IntentDescription("Activates a saved preset and shows it on your Discord profile.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Preset")
    var preset: PresetEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let saved = PrismStorage.loadPresets().first(where: { $0.id.uuidString == preset.id }) else {
            throw PresetIntentError.missing
        }
        var config = saved.config
        config.restartTimer()
        // Opening YouTube shouldn't replace the video you shared.
        if config.title.lowercased() == "youtube", let video = PrismStorage.currentVideo() {
            config = video
        }
        try await DiscordAPI.commit(config)
        return .result(dialog: "Loaded \(saved.name).")
    }
}

struct SetAppStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Status to App"
    static var description = IntentDescription("Shows an app as your status, with its icon and activity type.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "App")
    var app: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Opening YouTube shouldn't replace the video you shared.
        if app.trimmed.lowercased() == "youtube", let video = PrismStorage.currentVideo() {
            try await DiscordAPI.commit(video)
            return .result(dialog: "Still showing your video.")
        }
        var config: PresenceConfig
        if let preset = PrismStorage.preset(named: app) {
            config = preset.config
            if config.largeImage.trimmed.isEmpty, let found = await AppCatalog.lookup(app) {
                config.largeImage = found.iconURL
            }
        } else {
            config = PresenceConfig()
            if let found = await AppCatalog.lookup(app) {
                AppCatalog.use(found, in: &config)
            }
            config.title = app
            config.largeImageText = app
        }
        config.continueTimer(from: PrismStorage.showing)
        try await DiscordAPI.commit(config)
        return .result(dialog: "Now showing \(app).")
    }
}

extension YouTube.BadLink: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "That doesn't look like a YouTube video link."
    }
}

struct YouTubeStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Status from YouTube"
    static var description = IntentDescription("Shows that you're watching a shared YouTube video.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Video Link")
    var link: String

    @Parameter(title: "Minutes Already Watched")
    var minutesWatched: Int?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let video = try await DiscordAPI.shareYouTube(link, minutesWatched: minutesWatched)
        return .result(dialog: "Watching \(video.title).")
    }
}

struct UpdatePresenceIntent: AppIntent {
    static var title: LocalizedStringResource = "Update Discord Presence"
    static var description = IntentDescription("Sets your Prism presence and shows it on your Discord profile.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "App or Title")
    var appTitle: String

    @Parameter(title: "Activity Type", default: .playing)
    var activityType: IntentActivityType

    @Parameter(title: "Details", default: "")
    var details: String

    @Parameter(title: "State", default: "")
    var state: String

    @Parameter(title: "Large Image URL or Asset Key")
    var largeImage: String?

    @Parameter(title: "Large Image Tooltip")
    var largeImageText: String?

    @Parameter(title: "Small Image URL or Asset Key")
    var smallImage: String?

    @Parameter(title: "Small Image Tooltip")
    var smallImageText: String?

    // Kept so shortcuts built with Prism 1.0 keep working. Timer Mode overrides it.
    @Parameter(title: "Show Elapsed Timer", default: true)
    var showElapsedTimer: Bool

    @Parameter(title: "Timer Mode")
    var timerMode: IntentTimerMode?

    @Parameter(title: "Countdown Minutes")
    var countdownMinutes: Int?

    @Parameter(title: "Party Size")
    var partyCurrent: Int?

    @Parameter(title: "Party Maximum")
    var partyMax: Int?

    @Parameter(title: "Button 1 Label")
    var button1Label: String?

    @Parameter(title: "Button 1 URL (https)")
    var button1URL: String?

    @Parameter(title: "Button 2 Label")
    var button2Label: String?

    @Parameter(title: "Button 2 URL (https)")
    var button2URL: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var config = PresenceConfig()
        config.title = appTitle
        config.activityType = PrismActivityType(rawValue: activityType.rawValue) ?? .playing
        config.details = details
        config.state = state
        config.largeImage = largeImage ?? ""
        config.largeImageText = largeImageText ?? ""
        config.smallImage = smallImage ?? ""
        config.smallImageText = smallImageText ?? ""

        if let timerMode {
            config.timerMode = TimerMode(rawValue: timerMode.rawValue) ?? .elapsed
        } else {
            config.timerMode = showElapsedTimer ? .elapsed : .off
        }
        if let countdownMinutes {
            config.countdownSeconds = min(max(countdownMinutes, 1), 1439) * 60
        }
        if let partyCurrent, let partyMax, partyCurrent > 0, partyMax > 0 {
            config.partyEnabled = true
            config.partyCurrent = partyCurrent
            config.partyMax = partyMax
        }
        config.buttons = [
            PresenceButton(label: button1Label ?? "", url: button1URL ?? ""),
            PresenceButton(label: button2Label ?? "", url: button2URL ?? "")
        ].filter { !$0.label.isEmpty || !$0.url.isEmpty }

        if AppCatalog.needsIcon(config.largeImage, title: appTitle) {
            config.largeImage = await AppCatalog.lookup(appTitle)?.iconURL ?? ""
        }
        config.normalize()
        config.continueTimer(from: PrismStorage.showing)
        if appTitle.trimmed.lowercased() == "youtube", details.trimmed.isEmpty, state.trimmed.isEmpty,
           let video = PrismStorage.currentVideo() {
            config = video
        }
        try await DiscordAPI.commit(config)
        return .result(dialog: "Presence set to \(appTitle).")
    }
}

struct ClearPresenceIntent: AppIntent {
    static var title: LocalizedStringResource = "Clear Discord Presence"
    static var description = IntentDescription("Resets your Prism presence back to idle.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Only If Showing")
    var app: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Switching apps can run "closed" just before or after "opened". Wait, and
        // give way to any newer status.
        let generation = PrismStorage.generation
        try await Task.sleep(for: .seconds(4))
        guard generation == PrismStorage.generation else {
            PrismStorage.log("Skipped a clear: a newer status was sent")
            return .result(dialog: "Kept the newer status.")
        }
        // Sharing a video leaves YouTube, which fires "closed" for it.
        if app?.trimmed.lowercased() == "youtube", let shared = PrismStorage.videoSharedAt,
           Date().timeIntervalSince(shared) < 30 {
            PrismStorage.log("Skipped a clear: a video was just shared")
            return .result(dialog: "Kept the video.")
        }
        if let app, !app.trimmed.isEmpty, let showing = PrismStorage.published,
           showing.title.lowercased() != app.trimmed.lowercased() {
            PrismStorage.log("Skipped clearing \(app): showing \(showing.title)")
            return .result(dialog: "Kept \(showing.title).")
        }
        PrismStorage.log("Clear shortcut ran")
        try await DiscordAPI.commit(.idle)
        return .result(dialog: "Cleared Prism presence.")
    }
}

struct RefreshPresenceIntent: AppIntent {
    static var title: LocalizedStringResource = "Keep Prism Presence Alive"
    static var description = IntentDescription("Renews the current presence for another 20 minutes.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await DiscordAPI.shared.renew()
        return .result(dialog: "Presence renewed.")
    }
}

struct PrismAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SetAppStatusIntent(),
            phrases: ["Set my status to an app in \(.applicationName)"],
            shortTitle: "Set Status to App",
            systemImageName: "app.badge"
        )
        AppShortcut(
            intent: YouTubeStatusIntent(),
            phrases: ["Share a video to \(.applicationName)"],
            shortTitle: "YouTube Status",
            systemImageName: "play.rectangle"
        )
        AppShortcut(
            intent: LoadPresetIntent(),
            phrases: ["Load a preset in \(.applicationName)"],
            shortTitle: "Load Preset",
            systemImageName: "square.stack.3d.up"
        )
        AppShortcut(
            intent: UpdatePresenceIntent(),
            phrases: [
                "Update presence in \(.applicationName)",
                "Set status in \(.applicationName)"
            ],
            shortTitle: "Update Presence",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: RefreshPresenceIntent(),
            phrases: ["Keep my presence alive in \(.applicationName)"],
            shortTitle: "Keep Alive",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: ClearPresenceIntent(),
            phrases: ["Clear presence in \(.applicationName)"],
            shortTitle: "Clear Presence",
            systemImageName: "xmark.circle"
        )
    }
}
