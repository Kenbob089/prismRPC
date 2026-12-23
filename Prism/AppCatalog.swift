import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// iOS doesn't let an app list the other apps on a device, so names, icons and
// categories come from Apple's public App Store search.

struct AppInfo: Codable, Equatable, Identifiable {
    var bundleID: String
    var name: String
    var developer: String
    var genre: String
    var iconURL: String

    var id: String { bundleID }

    /// "Claude by Anthropic" -> "Claude", "Spotify: Music and Podcasts" -> "Spotify".
    var shortName: String {
        var result = name
        for separator in [":", " - ", " – ", " — ", " by ", " | "] {
            if let range = result.range(of: separator) {
                result = String(result[..<range.lowerBound])
            }
        }
        return result.trimmed.isEmpty ? name : result.trimmed
    }

    var activityType: PrismActivityType {
        switch genre {
        case "Music": return .listening
        case "Entertainment", "Photo & Video": return .watching
        default: return .playing
        }
    }
}

enum AppCatalog {
    private static let cacheKey = "prism.appCache.v1"

    /// Built into iOS: only accept Apple's own listing, never a look-alike.
    private static let builtIn: Set<String> = [
        "safari", "notes", "camera", "photos", "messages", "mail", "phone", "calendar", "settings",
        "clock", "maps", "music", "weather", "files", "reminders", "facetime", "calculator", "health"
    ]

    static func search(_ term: String) async throws -> [AppInfo] {
        let phone = try await search(term, entity: "software")
        return phone.isEmpty ? try await search(term, entity: "iPadSoftware") : phone
    }

    private static func search(_ term: String, entity: String) async throws -> [AppInfo] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term.trimmed),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 10
        let (data, _) = try await URLSession.shared.data(for: request)
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> [AppInfo] {
        struct Reply: Decodable {
            struct Item: Decodable {
                let bundleId: String?
                let trackName: String?
                let artistName: String?
                let primaryGenreName: String?
                let artworkUrl512: String?
                let artworkUrl100: String?
            }
            let results: [Item]
        }
        return try JSONDecoder().decode(Reply.self, from: data).results.compactMap { item in
            guard let id = item.bundleId, let name = item.trackName,
                  let icon = item.artworkUrl512 ?? item.artworkUrl100 else { return nil }
            return AppInfo(bundleID: id, name: name, developer: item.artistName ?? "",
                           genre: item.primaryGenreName ?? "", iconURL: icon)
        }
    }

    /// A confident match only. A wrong icon is worse than none.
    static func bestMatch(_ name: String, in list: [AppInfo]) -> AppInfo? {
        let wanted = name.trimmed.lowercased()
        guard !wanted.isEmpty else { return nil }
        let pool = builtIn.contains(wanted) ? list.filter { $0.developer == "Apple" } : list

        func maker(_ app: AppInfo) -> String {
            app.developer.lowercased().split(separator: " ").first.map(String.init) ?? ""
        }
        return pool.first { $0.name.lowercased() == wanted }
            ?? pool.first { $0.shortName.lowercased() == wanted }
            ?? pool.first { $0.name.lowercased() == "\(maker($0)) \(wanted)" }
    }

    /// Cached, so automations stay fast and Apple's rate limit isn't hit.
    static func lookup(_ name: String) async -> AppInfo? {
        let key = name.trimmed.lowercased()
        var cache = loadCache()
        if let known = cache[key] { return known }
        guard let results = try? await search(name), let match = bestMatch(name, in: results) else { return nil }
        cache = loadCache()
        cache[key] = match
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
        return match
    }

    private static func loadCache() -> [String: AppInfo] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return [:] }
        return (try? JSONDecoder().decode([String: AppInfo].self, from: data)) ?? [:]
    }

    /// True when a shortcut handed us something that isn't a usable image,
    /// such as an app's "Icon" variable turned into text.
    static func needsIcon(_ image: String, title: String) -> Bool {
        switch ImageReference(image) {
        case .secureURL: return false
        case .assetKey:
            let value = image.trimmed.lowercased()
            return value == "icon" || value.contains(".") || value == title.trimmed.lowercased()
        case .empty, .insecureURL, .invalidURL: return true
        }
    }

    static func use(_ app: AppInfo, in config: inout PresenceConfig) {
        config.title = app.shortName
        config.activityType = app.activityType
        config.largeImage = app.iconURL
        config.largeImageText = app.shortName
        config.timerStartedAt = nil
    }
}
