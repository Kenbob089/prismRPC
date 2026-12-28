import AppIntents
import Foundation

enum IntentActivityType: String, AppEnum {
    case playing = "Playing"
    case streaming = "Streaming"
    case listening = "Listening"
    case watching = "Watching"
    case competing = "Competing"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Activity Type"

    static var caseDisplayRepresentations: [IntentActivityType: DisplayRepresentation] = [
        .playing: "Playing",
        .streaming: "Streaming",
        .listening: "Listening",
        .watching: "Watching",
        .competing: "Competing"
    ]
}

enum IntentTimerMode: String, AppEnum {
    case elapsed = "elapsed"
    case countdown = "countdown"
    case clock = "clock"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Timer Mode"

    static var caseDisplayRepresentations: [IntentTimerMode: DisplayRepresentation] = [
        .elapsed: "Elapsed",
        .countdown: "Countdown",
        .clock: "Local Time"
    ]
}

enum IntentStatusDisplay: String, AppEnum {
    case name, details, state

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Members List"
    static var caseDisplayRepresentations: [IntentStatusDisplay: DisplayRepresentation] = [
        .name: "Title", .details: "Details", .state: "State"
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

enum PresetIntentError: LocalizedError, CustomLocalizedStringResourceConvertible {
    case missing

    var errorDescription: String? { "That preset no longer exists in Prism." }

    var localizedStringResource: LocalizedStringResource {
        "That preset no longer exists in Prism."
    }
}

/// Logs each run and shows a failure inside the app too.
private func reporting(_ name: String, gated: Bool = true,
                       _ work: () async throws -> String) async throws -> String {
    PrismStorage.log("Shortcut: \(name)")
    // Turned off or paused: automations succeed quietly and change nothing.
    if gated, let why = PrismStorage.holdReason {
        PrismStorage.log("Skipped \(name): \(why)")
        return "\(why) Nothing was changed."
    }
    do {
        let message = try await work()
        PrismStorage.shortcutError = nil
        return message
    } catch {
        PrismStorage.shortcutError = "\(name) shortcut failed: \(error.localizedDescription)"
        PrismStorage.log("Error: \(name): \(error.localizedDescription)")
        NotificationCenter.default.post(name: .prismStoreChanged, object: nil)
        throw error
    }
}

enum PowerChange: String, AppEnum {
    case toggle, on, off

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Change"
    static var caseDisplayRepresentations: [PowerChange: DisplayRepresentation] = [
        .toggle: "Toggle", .on: "Turn On", .off: "Turn Off"
    ]
}

struct PrismPowerIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Prism On or Off"
    static var description = IntentDescription("Off takes your status down and stops other Prism actions until it is on again.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Change", default: .toggle)
    var change: PowerChange

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await reporting("Power", gated: false) {
            let on = change == .toggle ? PrismStorage.disabled : change == .on
            defer { NotificationCenter.default.post(name: .prismStoreChanged, object: nil) }
            try await DiscordAPI.shared.setEnabled(on)
            return on ? "Prism is on." : "Prism is off."
        }
        return .result(dialog: "\(message)")
    }
}

enum PauseChange: String, AppEnum {
    case toggle, pause, resume

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Change"
    static var caseDisplayRepresentations: [PauseChange: DisplayRepresentation] = [
        .toggle: "Toggle", .pause: "Pause", .resume: "Resume"
    ]
}

struct PausePresenceIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause or Resume Prism Status"
    static var description = IntentDescription("Hides your status for now, and brings it back where it left off.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Change", default: .toggle)
    var change: PauseChange

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await reporting("Pause", gated: false) {
            if PrismStorage.disabled { return "Prism is turned off." }
            let pause = change == .toggle ? PrismStorage.paused == nil : change == .pause
            defer { NotificationCenter.default.post(name: .prismStoreChanged, object: nil) }
            if pause {
                try await DiscordAPI.shared.pause()
                return "Status paused."
            }
            try await DiscordAPI.shared.resume()
            return "Status resumed."
        }
        return .result(dialog: "\(message)")
    }
}

struct LoadPresetIntent: AppIntent {
    static var title: LocalizedStringResource = "Load Prism Preset"
    static var description = IntentDescription("Activates a saved preset and shows it on your Discord profile.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Preset")
    var preset: PresetEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await reporting("Load Preset") {
            guard let saved = PrismStorage.loadPresets().first(where: { $0.id.uuidString == preset.id }) else {
                throw PresetIntentError.missing
            }
            var config = saved.config
            config.continueTimer(from: PrismStorage.showing)
            // Opening YouTube shouldn't replace the video you shared.
            if config.title.lowercased() == "youtube", let video = PrismStorage.currentVideo() {
                config = video
            }
            try await DiscordAPI.commit(config)
            return "Loaded \(saved.name)."
        }
        return .result(dialog: "\(message)")
    }
}

struct SetAppStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Status to App"
    static var description = IntentDescription("Shows an app as your status, with its icon and activity type.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "App")
    var app: String

    @Parameter(title: "Rounded iOS Icon", description: "Only changes this action. Leave empty to use Prism's setting.")
    var roundedIcon: Bool?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await reporting("Set Status to App \(app)") {
            // With website detection on, the Safari extension looks after Safari.
            if PrismStorage.siteDetection && app.trimmed.lowercased() == "safari" {
                return "Website detection looks after Safari."
            }
            // Opening YouTube shouldn't replace the video you shared.
            if app.trimmed.lowercased() == "youtube", let video = PrismStorage.currentVideo() {
                try await DiscordAPI.commit(video)
                return "Still showing your video."
            }
            // Claim the turn now: looking up an icon can take a while.
            let ticket = PrismStorage.takeTicket()
            let preset = PrismStorage.preset(named: app)
            let found = await AppCatalog.lookup(app)
            guard ticket == PrismStorage.generation else { return "A newer status was sent." }
            var config = AppStatus.config(named: app, found: found, preset: preset, useRich: PrismStorage.richApps)
            config.roundIcon = roundedIcon
            config.continueTimer(from: PrismStorage.showing)
            if let found { PrismStorage.remember(found) }
            try await DiscordAPI.commit(config)
            return "Now showing \(app)."
        }
        return .result(dialog: "\(message)")
    }
}

struct SetGameStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Status to Game"
    static var description = IntentDescription("Shows one of the games Discord recognises.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Game")
    var game: String

    @Parameter(title: "Platform")
    var platform: IntentPlatform?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await reporting("Set Status to Game \(game)") {
            let ticket = PrismStorage.takeTicket()
            let games = try await GameCatalog.load()
            guard let match = GameCatalog.search(game, in: games, limit: 1).first else {
                throw GameIntentError.missing
            }
            guard ticket == PrismStorage.generation else { return "A newer status was sent." }
            let game = await GameCatalog.withIcon(match)
            guard ticket == PrismStorage.generation else { return "A newer status was sent." }
            PrismStorage.remember(game)
            var config = GameCatalog.config(for: game, platform: platform?.rawValue ?? game.platform ?? "ios")
            config.continueTimer(from: PrismStorage.showing)
            try await DiscordAPI.commit(config)
            return "Now showing \(match.name)."
        }
        return .result(dialog: "\(message)")
    }
}

enum GameIntentError: LocalizedError, CustomLocalizedStringResourceConvertible {
    case missing

    var errorDescription: String? { "Discord's game list has no game by that name." }
    var localizedStringResource: LocalizedStringResource { "Discord's game list has no game by that name." }
}

extension GameCatalog.Unavailable: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "Couldn't get Discord's game list." }
}

enum IntentPlatform: String, AppEnum {
    case ios, android, desktop, ps5, ps4, xbox
    case metaQuest = "meta_quest"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Platform"

    static var caseDisplayRepresentations: [IntentPlatform: DisplayRepresentation] = [
        .ios: "iOS", .android: "Android", .desktop: "Desktop", .ps5: "PlayStation 5",
        .ps4: "PlayStation 4", .xbox: "Xbox", .metaQuest: "Meta Quest"
    ]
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

    @Parameter(title: "Timestamp", description: "Where you are in the video, such as 1:23. Uses the link's time if empty.")
    var timestamp: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await reporting("YouTube") {
            let video = try await DiscordAPI.shareYouTube(link, timestamp: timestamp)
            return "Watching \(video.title)."
        }
        return .result(dialog: "\(message)")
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

    @Parameter(title: "Timer Mode")
    var timerMode: IntentTimerMode?

    @Parameter(title: "Elapsed Starts At (Minutes)")
    var elapsedStartMinutes: Int?

    @Parameter(title: "Members List Shows")
    var membersList: IntentStatusDisplay?

    @Parameter(title: "Countdown Minutes")
    var countdownMinutes: Int?

    @Parameter(title: "Party Size")
    var partyCurrent: Int?

    @Parameter(title: "Party Maximum")
    var partyMax: Int?

    @Parameter(title: "Stream Link (Twitch or YouTube)")
    var streamURL: String?

    @Parameter(title: "Button 1 Label")
    var button1Label: String?

    @Parameter(title: "Button 1 URL (https)")
    var button1URL: String?

    @Parameter(title: "Button 2 Label")
    var button2Label: String?

    @Parameter(title: "Button 2 URL (https)")
    var button2URL: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await reporting("Update Presence \(appTitle)") {
            let ticket = PrismStorage.takeTicket()
        var config = PresenceConfig()
        config.title = appTitle
        config.activityType = PrismActivityType(rawValue: activityType.rawValue) ?? .playing
        config.details = details
        config.state = state
        config.streamURL = streamURL ?? ""
        config.largeImage = largeImage ?? ""
        config.largeImageText = largeImageText ?? ""
        config.smallImage = smallImage ?? ""
        config.smallImageText = smallImageText ?? ""

        if let timerMode {
            config.timerMode = TimerMode(rawValue: timerMode.rawValue) ?? .elapsed
        }
        config.elapsedStart = max(0, elapsedStartMinutes ?? 0) * 60
        config.statusDisplay = membersList?.rawValue ?? "name"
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

        if config.activityType == .streaming { await StreamLink.fill(&config, replacing: false) }
        if AppCatalog.needsIcon(config.largeImage, title: appTitle) {
            config.largeImage = await AppCatalog.lookup(appTitle)?.iconURL ?? ""
        }
        config.normalize()
        config.continueTimer(from: PrismStorage.showing)
        if appTitle.trimmed.lowercased() == "youtube", details.trimmed.isEmpty, state.trimmed.isEmpty,
           let video = PrismStorage.currentVideo() {
            config = video
        }
        guard ticket == PrismStorage.generation else { return "A newer status was sent." }
        try await DiscordAPI.commit(config)
        return "Presence set to \(appTitle)."
        }
        return .result(dialog: "\(message)")
    }
}

struct ClearPresenceIntent: AppIntent {
    static var title: LocalizedStringResource = "Clear Discord Presence"
    static var description = IntentDescription("Resets your Prism presence back to idle.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Only If Showing")
    var app: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let why = PrismStorage.holdReason { return .result(dialog: "\(why)") }
        // Switching apps can run "closed" just before or after "opened". Wait, and
        // give way to any newer status.
        if PrismStorage.siteDetection, app?.trimmed.lowercased() == "safari",
           !(PrismStorage.published.map(AppStatus.isSafari) ?? false) {
            await StayOnline.leaveSite()
            return .result(dialog: "Left Safari.")
        }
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
           ![showing.title, showing.sourceApp ?? ""].contains(where: { $0.lowercased() == app.trimmed.lowercased() }) {
            PrismStorage.log("Skipped clearing \(app): showing \(showing.title)")
            return .result(dialog: "Kept \(showing.title).")
        }
        _ = try await reporting("Clear") {
            try await DiscordAPI.commit(.idle)
            return "Cleared"
        }
        return .result(dialog: "Cleared Prism presence.")
    }
}

struct RefreshPresenceIntent: AppIntent {
    static var title: LocalizedStringResource = "Keep Prism Presence Alive"
    static var description = IntentDescription("Renews the current presence for another 20 minutes.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await reporting("Keep Alive") {
            try await DiscordAPI.shared.renew()
            return "Renewed"
        }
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
            intent: SetGameStatusIntent(),
            phrases: ["Set my status to a game in \(.applicationName)"],
            shortTitle: "Set Status to Game",
            systemImageName: "gamecontroller"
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
            intent: PrismPowerIntent(),
            phrases: ["Turn \(.applicationName) on or off"],
            shortTitle: "Prism On or Off",
            systemImageName: "power"
        )
        AppShortcut(
            intent: PausePresenceIntent(),
            phrases: ["Pause my \(.applicationName) status"],
            shortTitle: "Pause or Resume",
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: ClearPresenceIntent(),
            phrases: ["Clear presence in \(.applicationName)"],
            shortTitle: "Clear Presence",
            systemImageName: "xmark.circle"
        )
    }
}
