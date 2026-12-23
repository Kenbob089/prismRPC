import Foundation

// Foundation-only models shared by the UI, the URL API and Apple Shortcuts.

enum PrismActivityType: String, CaseIterable, Identifiable, Codable {
    case playing = "Playing"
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

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "None"
        case .elapsed: return "Elapsed"
        case .countdown: return "Countdown"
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
    var partyEnabled = false
    var partyCurrent = 1
    var partyMax = 5
    var buttons: [PresenceButton] = []

    static let maxButtons = 2
    static let maxCountdown = 86_399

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
        partyEnabled = value(.partyEnabled, false)
        partyCurrent = value(.partyCurrent, 1)
        partyMax = value(.partyMax, 5)
        buttons = value(.buttons, [])
        normalize()
    }

    mutating func normalize() {
        countdownSeconds = min(max(countdownSeconds, 1), Self.maxCountdown)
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
            timerStartedAt = now
        }
    }

    mutating func restartTimer(at now: Date = Date()) {
        timerStartedAt = timerMode == .off ? nil : now
    }

    func payload(at now: Date = Date()) -> PresencePayload {
        var safe = self
        safe.normalize()
        let start: Int? = safe.timerMode == .off ? nil : Int((safe.timerStartedAt ?? now).timeIntervalSince1970)
        let end: Int? = safe.timerMode == .countdown ? start.map { $0 + safe.countdownSeconds } : nil
        let links = safe.buttons.filter(\.isValid).prefix(Self.maxButtons).map {
            PayloadButton(label: String($0.label.trimmed.prefix(32)), url: $0.url.trimmed)
        }
        return PresencePayload(
            title: safe.title.trimmed.isEmpty ? "Prism" : String(safe.title.trimmed.prefix(128)),
            activityType: safe.activityType.rawValue,
            details: String(safe.details.trimmed.prefix(128)),
            state: String(safe.state.trimmed.prefix(128)),
            largeImage: safe.largeImage.nilIfBlank,
            largeImageText: safe.largeImageText.nilIfBlank,
            smallImage: safe.smallImage.nilIfBlank,
            smallImageText: safe.smallImageText.nilIfBlank,
            startTimestamp: start,
            endTimestamp: end,
            partyCurrent: safe.partyEnabled ? safe.partyCurrent : nil,
            partyMax: safe.partyEnabled ? safe.partyMax : nil,
            buttons: links.isEmpty ? nil : links,
            updatedAt: ISO8601DateFormatter().string(from: now)
        )
    }
}

struct PayloadButton: Codable, Equatable {
    let label: String
    let url: String
}

struct PresencePayload: Codable {
    let title: String
    let activityType: String
    let details: String
    let state: String
    let largeImage: String?
    let largeImageText: String?
    let smallImage: String?
    let smallImageText: String?
    let startTimestamp: Int?
    let endTimestamp: Int?
    let partyCurrent: Int?
    let partyMax: Int?
    let buttons: [PayloadButton]?
    let updatedAt: String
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
            make("Spotify", "music.note", "#1DB954", .listening, "Listening to music", "On iPhone", .elapsed),
            make("YouTube", "play.rectangle.fill", "#FF3B30", .watching, "Watching videos", "On iPhone", .elapsed),
            make("Safari", "safari.fill", "#0A84FF", .playing, "Browsing the web", "On iPhone", .elapsed),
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
