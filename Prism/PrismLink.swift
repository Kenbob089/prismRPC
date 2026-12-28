import Foundation

/// The prism:// URL API.
enum PrismLink {
    static let scheme = "prism"

    enum Action: Equatable {
        case oauthCallback
        case update([String: String])
        case preset(String)
        case clear
        case youtube(String)
    }

    static func parse(_ url: URL) -> Action? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let params = queryItems(url)
        switch url.host?.lowercased() ?? "" {
        case "update": return .update(params)
        case "preset": return params["name"].map { Action.preset($0) }
        case "clear": return .clear
        case "youtube": return params["url"].map { Action.youtube($0) }
        case "oauthcallback": return .oauthCallback
        default: return nil
        }
    }

    /// Lower-cased keys. A repeated key keeps the last value instead of crashing.
    static func queryItems(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name.lowercased(), $0.value ?? "") },
                          uniquingKeysWith: { _, last in last })
    }

    /// Partial update: only the parameters that are present change.
    static func apply(_ params: [String: String], to config: inout PresenceConfig, at now: Date = Date()) {
        func first(_ keys: String...) -> String? {
            keys.lazy.compactMap { params[$0] }.first
        }
        let oldTitle = config.title
        var timerChanged = false

        if let title = first("title", "app"), !title.isEmpty {
            config.title = title
            // A different title is no longer the game picked before.
            if title != oldTitle {
                if !config.applicationID.isEmpty { config.platform = "ios" }
                config.applicationID = ""
                config.sourceApp = nil
            }
        }
        if let raw = first("type"), let type = PrismActivityType.matching(raw) { config.activityType = type }
        if let value = first("details") { config.details = value }
        if let value = first("state") { config.state = value }
        if let value = first("largeimage", "large_image") { config.largeImage = value }
        if let value = first("largeimagetext", "large_image_text") { config.largeImageText = value }
        if let value = first("smallimage", "small_image") { config.smallImage = value }
        if let value = first("smallimagetext", "small_image_text") { config.smallImageText = value }

        if let zone = first("zone") { config.clockZone = zone }
        if let shift = first("shift").flatMap(Int.init) { config.clockShift = shift % 86_400 }
        if let raw = first("timer"), let mode = TimerMode(rawValue: raw.lowercased()) {
            config.timerMode = mode
            timerChanged = true
        }
        if let start = first("start").flatMap({ Int($0) }) {
            config.elapsedStart = start
            timerChanged = true
        }
        if let raw = first("show") { config.statusDisplay = raw.lowercased() }
        if let seconds = first("duration").flatMap({ Int($0) }) {
            config.countdownSeconds = min(max(seconds, 1), PresenceConfig.maxCountdown)
            timerChanged = true
        } else if let minutes = first("minutes").flatMap({ Int($0) }) {
            config.countdownSeconds = min(max(minutes, 1), 1439) * 60
            timerChanged = true
        }

        let current = first("partycurrent")
        let maximum = first("partymax")
        if current != nil || maximum != nil {
            if (current ?? "x").isEmpty || (maximum ?? "x").isEmpty || current == "0" || maximum == "0" {
                config.partyEnabled = false
            } else {
                config.partyEnabled = true
                if let value = maximum.flatMap({ Int($0) }) { config.partyMax = value }
                if let value = current.flatMap({ Int($0) }) { config.partyCurrent = value }
            }
        }

        var buttons = config.buttons
        for index in 0..<PresenceConfig.maxButtons {
            let label = first("button\(index + 1)label")
            let link = first("button\(index + 1)url")
            guard label != nil || link != nil else { continue }
            while buttons.count <= index { buttons.append(PresenceButton()) }
            if let label { buttons[index].label = label }
            if let link { buttons[index].url = link }
        }
        config.buttons = buttons.filter { !$0.label.isEmpty || !$0.url.isEmpty }

        config.normalize()
        if timerChanged || config.title != oldTitle {
            config.restartTimer(at: now)
        }
    }

    static func updateURL(for config: PresenceConfig) -> String {
        var items = [
            URLQueryItem(name: "title", value: config.title),
            URLQueryItem(name: "type", value: config.activityType.rawValue),
            URLQueryItem(name: "details", value: config.details),
            URLQueryItem(name: "state", value: config.state),
            URLQueryItem(name: "largeImage", value: config.largeImage),
            URLQueryItem(name: "largeImageText", value: config.largeImageText),
            URLQueryItem(name: "smallImage", value: config.smallImage),
            URLQueryItem(name: "smallImageText", value: config.smallImageText),
            URLQueryItem(name: "timer", value: config.timerMode.rawValue)
        ]
        if config.timerMode == .clock {
            if !config.clockZone.isEmpty { items.append(URLQueryItem(name: "zone", value: config.clockZone)) }
            if config.clockShift != 0 { items.append(URLQueryItem(name: "shift", value: String(config.clockShift))) }
        }
        if config.timerMode == .elapsed && config.elapsedStart > 0 {
            items.append(URLQueryItem(name: "start", value: String(config.elapsedStart)))
        }
        if config.statusDisplay != "name" { items.append(URLQueryItem(name: "show", value: config.statusDisplay)) }
        if config.timerMode == .countdown {
            items.append(URLQueryItem(name: "duration", value: String(config.countdownSeconds)))
        }
        items.append(URLQueryItem(name: "partyCurrent", value: config.partyEnabled ? String(config.partyCurrent) : "0"))
        items.append(URLQueryItem(name: "partyMax", value: config.partyEnabled ? String(config.partyMax) : "0"))
        for index in 0..<PresenceConfig.maxButtons {
            let button = index < config.buttons.count ? config.buttons[index] : PresenceButton()
            items.append(URLQueryItem(name: "button\(index + 1)Label", value: button.label))
            items.append(URLQueryItem(name: "button\(index + 1)URL", value: button.url))
        }
        return build(host: "update", items: items)
    }

    static func presetURL(name: String) -> String {
        build(host: "preset", items: [URLQueryItem(name: "name", value: name)])
    }

    private static func build(host: String, items: [URLQueryItem]) -> String {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = items
        return components.string ?? "\(scheme)://\(host)"
    }
}
