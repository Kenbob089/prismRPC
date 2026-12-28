import Foundation

// Foundation-only models shared by the UI, the URL API and Apple Shortcuts.

enum PrismActivityType: String, CaseIterable, Identifiable, Codable {
    case playing = "Playing"
    case streaming = "Streaming"
    case listening = "Listening"
    case watching = "Watching"
    case competing = "Competing"

    var id: String { rawValue }

    static func matching(_ raw: String) -> PrismActivityType? {
        allCases.first { $0.rawValue.lowercased() == raw.lowercased() }
    }
}

enum TimerMode: String, CaseIterable, Identifiable, Codable {
    case off = "none"
    case elapsed = "elapsed"
    case countdown = "countdown"
    case clock = "clock"

    var id: String { rawValue }

    /// What can be picked. `off` only remains for the cleared state and old saves,
    /// since Discord shows an elapsed time either way.
    static let choices: [TimerMode] = [.elapsed, .countdown, .clock]

    var label: String {
        switch self {
        case .off: return "None"
        case .elapsed: return "Elapsed"
        case .countdown: return "Countdown"
        case .clock: return "Clock"
        }
    }
}

struct PresenceButton: Identifiable, Codable, Equatable {
    var id = UUID()
    var label: String = ""
    var url: String = ""

    var isValid: Bool {
        let link = url.trimmed
        guard !label.trimmed.isEmpty,
              link.count <= 512,
              let parsed = URL(string: link),
              parsed.scheme?.lowercased() == "https",
              let host = parsed.host, !host.isEmpty else { return false }
        return true
    }
}

struct PresenceConfig: Codable, Equatable {
    var title = "Prism"
    var activityType = PrismActivityType.playing
    var details = ""
    var state = ""
    var largeImage = ""
    var largeImageText = ""
    var smallImage = ""
    var smallImageText = ""
    var timerMode = TimerMode.elapsed
    var countdownSeconds = 1800
    var timerStartedAt: Date?
    /// Where the Elapsed timer starts counting from, in seconds.
    var elapsedStart = 0
    /// What the members list names the status by: "name", "details" or "state".
    var statusDisplay = "name"
    /// The Clock timer's time zone, or empty for the device's own.
    var clockZone = ""
    /// How far the clock is set ahead of (or behind) that zone's real time, in seconds.
    var clockShift = 0
    var partyEnabled = false
    var partyCurrent = 1
    var partyMax = 5
    var buttons: [PresenceButton] = []
    /// Which device Discord says it is on.
    var platform = "ios"
    /// Set when the status is one of Discord's own games.
    var applicationID = ""
    /// A Twitch or YouTube link, for the Streaming type.
    var streamURL = ""
    /// Set by a shortcut to override the app's rounded icon setting for one status.
    var roundIcon: Bool?
    /// The app a status was made for, when its title may say something else.
    var sourceApp: String?

    static let platforms: [(id: String, label: String)] = [
        ("ios", "iOS"), ("android", "Android"), ("desktop", "Desktop"), ("ps5", "PlayStation 5"),
        ("ps4", "PlayStation 4"), ("xbox", "Xbox"), ("meta_quest", "Meta Quest")
    ]

    static let maxButtons = 2
    static let maxCountdown = 86_399
    static let maxElapsedStart = 99 * 3600 + 59 * 60
    static let statusDisplays: [(id: String, label: String)] = [
        ("name", "Title"), ("details", "Details"), ("state", "State")
    ]

    static var idle: PresenceConfig {
        var config = PresenceConfig()
        config.state = "Idle"
        config.timerMode = .off
        return config
    }

    init() {}

    // Lenient decoding, so adding fields later never wipes saved presets.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        title = value(.title, "Prism")
        activityType = value(.activityType, .playing)
        details = value(.details, "")
        state = value(.state, "")
        largeImage = value(.largeImage, "")
        largeImageText = value(.largeImageText, "")
        smallImage = value(.smallImage, "")
        smallImageText = value(.smallImageText, "")
        timerMode = value(.timerMode, .elapsed)
        countdownSeconds = value(.countdownSeconds, 1800)
        timerStartedAt = (try? c.decodeIfPresent(Date.self, forKey: .timerStartedAt)) ?? nil
        elapsedStart = value(.elapsedStart, 0)
        statusDisplay = value(.statusDisplay, "name")
        clockZone = value(.clockZone, "")
        clockShift = value(.clockShift, 0)
        partyEnabled = value(.partyEnabled, false)
        partyCurrent = value(.partyCurrent, 1)
        partyMax = value(.partyMax, 5)
        buttons = value(.buttons, [])
        platform = value(.platform, "ios")
        applicationID = value(.applicationID, "")
        streamURL = value(.streamURL, "")
        roundIcon = (try? c.decodeIfPresent(Bool.self, forKey: .roundIcon)) ?? nil
        sourceApp = (try? c.decodeIfPresent(String.self, forKey: .sourceApp)) ?? nil
        normalize()
    }

    mutating func normalize() {
        // Discord refuses platforms it doesn't know, such as the old Samsung TV choice.
        if !Self.platforms.contains(where: { $0.id == platform }) { platform = "ios" }
        countdownSeconds = min(max(countdownSeconds, 1), Self.maxCountdown)
        elapsedStart = min(max(elapsedStart, 0), Self.maxElapsedStart)
        if !Self.statusDisplays.contains(where: { $0.id == statusDisplay }) { statusDisplay = "name" }
        if timerMode == .off && !isIdle { timerMode = .elapsed }
        partyMax = min(max(partyMax, 1), 999)
        partyCurrent = min(max(partyCurrent, 1), partyMax)
        if buttons.count > Self.maxButtons {
            buttons = Array(buttons.prefix(Self.maxButtons))
        }
    }

    func isCountdownExpired(at now: Date = Date()) -> Bool {
        guard timerMode == .countdown, let start = timerStartedAt else { return false }
        return start.addingTimeInterval(TimeInterval(countdownSeconds)) <= now
    }

    /// Starts the timer if it isn't running (or a countdown has finished).
    /// A running timer is left alone, so re-syncing doesn't reset it.
    mutating func ensureTimerRunning(at now: Date = Date()) {
        if timerMode == .off {
            timerStartedAt = nil
        } else if timerStartedAt == nil || isCountdownExpired(at: now) {
            restartTimer(at: now)
        }
    }

    /// Re-sending the status that is already showing keeps its timer going.
    mutating func continueTimer(from shown: PresenceConfig?, at now: Date = Date()) {
        if let shown, shown.title == title, shown.timerMode == timerMode,
           shown.countdownSeconds == countdownSeconds, shown.elapsedStart == elapsedStart, let start = shown.timerStartedAt {
            timerStartedAt = start
            ensureTimerRunning(at: now)
        } else {
            restartTimer(at: now)
        }
    }

    /// The time of day the Clock timer shows, in seconds since midnight.
    func clockSeconds(at date: Date = Date()) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: clockZone) ?? .current
        let time = calendar.dateComponents([.hour, .minute, .second], from: date)
        let seconds = (time.hour ?? 0) * 3600 + (time.minute ?? 0) * 60 + (time.second ?? 0)
        return ((seconds + clockShift % 86_400) % 86_400 + 86_400) % 86_400
    }

    /// Sets the clock to read this time of day now; it keeps ticking from there.
    mutating func setClock(hour: Int, minute: Int, at date: Date = Date()) {
        clockShift = 0
        let real = clockSeconds(at: date)
        var shift = hour * 3600 + minute * 60 - (real - real % 60)
        if shift > 43_200 { shift -= 86_400 }
        if shift <= -43_200 { shift += 86_400 }
        clockShift = shift
    }

    mutating func restartTimer(at now: Date = Date()) {
        switch timerMode {
        case .off: timerStartedAt = nil
        case .elapsed: timerStartedAt = now.addingTimeInterval(-TimeInterval(elapsedStart))
        default: timerStartedAt = now
        }
    }

    /// The same status, ignoring its timer.
    func isSameStatus(as other: PresenceConfig) -> Bool {
        title == other.title && details == other.details && state == other.state
            && activityType == other.activityType && largeImage == other.largeImage
            && applicationID == other.applicationID && platform == other.platform
    }

    /// "Clear presence" produces this state.
    var isIdle: Bool {
        title == "Prism" && state == "Idle" && details.trimmed.isEmpty
            && largeImage.trimmed.isEmpty && timerMode == .off
    }
}

/// A status set aside by Pause, and when.
struct PausedStatus: Codable, Equatable {
    var config: PresenceConfig?
    var at: Date
}

struct PresencePreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var icon: String
    var colorHex: String
    var isFavorite = false
    var config: PresenceConfig

    static func starter() -> [PresencePreset] {
        func make(_ name: String, _ icon: String, _ color: String, _ type: PrismActivityType,
                  _ details: String, _ state: String, _ timer: TimerMode) -> PresencePreset {
            var config = PresenceConfig()
            config.title = name
            config.activityType = type
            config.details = details
            config.state = state
            config.timerMode = timer
            return PresencePreset(name: name, icon: icon, colorHex: color, config: config)
        }
        return [
            make("Spotify", "music.note", "#1DB954", .listening, "Listening to music", Device.onText, .elapsed),
            make("YouTube", "play.rectangle.fill", "#FF3B30", .watching, "Watching videos", Device.onText, .elapsed),
            make("Safari", "safari.fill", "#0A84FF", .playing, "Browsing the web", Device.onText, .elapsed),
            make("Gaming", "gamecontroller.fill", "#AF52DE", .playing, "In a game", "Mobile", .elapsed),
            make("Idle", "moon.zzz.fill", "#8E8E93", .playing, "", "Idle", .off)
        ]
    }
}

enum ImageReference: Equatable {
    case empty
    case secureURL(URL)
    case insecureURL
    case invalidURL
    case assetKey

    init(_ raw: String) {
        let text = raw.trimmed
        if text.isEmpty { self = .empty; return }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") {
            self = .insecureURL
        } else if lower.hasPrefix("https://") {
            if !text.contains(" "), let url = URL(string: text), let host = url.host, host.contains(".") {
                self = .secureURL(url)
            } else {
                self = .invalidURL
            }
        } else if text.contains("/") || text.contains(" ") || text.contains("://") {
            self = .invalidURL
        } else {
            self = .assetKey
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfBlank: String? { trimmed.isEmpty ? nil : trimmed }
}

/// Which kind of device this is, for wording such as "On iPad".
enum Device {
    static let isPad: Bool = {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return machine.hasPrefix("iPad")
    }()

    static var onText: String { isPad ? "On iPad" : "On iPhone" }

    /// Statuses saved with the iPhone wording are corrected on an iPad.
    static func localize(_ config: inout PresenceConfig) {
        guard isPad else { return }
        if config.details == "On iPhone" { config.details = onText }
        if config.state == "On iPhone" { config.state = onText }
    }
}
