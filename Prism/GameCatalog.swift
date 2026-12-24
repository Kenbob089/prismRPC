import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A game from the public list Discord uses to recognise what you're playing.
struct Game: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var icon: String?
    var aliases: [String]

    var iconURL: String {
        icon.map { "https://cdn.discordapp.com/app-icons/\(id)/\($0).png?size=512" } ?? ""
    }
}

enum GameCatalog {
    static var source = "https://discord.com/api/v10/applications/detectable"
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    private static var file: URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return folder.appendingPathComponent("prism-games.json")
    }

    struct Unavailable: LocalizedError {
        var errorDescription: String? { "Couldn't get Discord's game list. Check your connection." }
    }

    static func decode(_ data: Data) throws -> [Game] {
        struct Item: Decodable {
            let id: String
            let name: String
            let icon_hash: String?
            let icon: String?
            let aliases: [String]?
        }
        return try JSONDecoder().decode([Item].self, from: data).map {
            Game(id: $0.id, name: $0.name, icon: $0.icon_hash ?? $0.icon, aliases: $0.aliases ?? [])
        }
    }

    /// The list is several megabytes, so a slimmed copy is kept for a week.
    static func load() async throws -> [Game] {
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Game].self, from: $0) }
        let changed = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if let saved, let changed, Date().timeIntervalSince(changed) < maxAge { return saved }
        do {
            var request = URLRequest(url: URL(string: source)!)
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Unavailable() }
            let games = try decode(data)
            try? JSONEncoder().encode(games).write(to: file)
            return games
        } catch {
            if let saved { return saved }
            throw Unavailable()
        }
    }

    /// Exact names first, then names starting with the term, then names containing it.
    static func search(_ term: String, in games: [Game], limit: Int = 50) -> [Game] {
        let wanted = term.trimmed.lowercased()
        guard !wanted.isEmpty else { return [] }
        var ranked: [(Int, Game)] = []
        for game in games {
            let names = ([game.name] + game.aliases).map { $0.lowercased() }
            if names.contains(wanted) {
                ranked.append((0, game))
            } else if names.contains(where: { $0.hasPrefix(wanted) }) {
                ranked.append((1, game))
            } else if names.contains(where: { $0.contains(wanted) }) {
                ranked.append((2, game))
            }
        }
        return ranked.sorted { ($0.0, $0.1.name.count) < ($1.0, $1.1.name.count) }.prefix(limit).map(\.1)
    }

    static func config(for game: Game, platform: String) -> PresenceConfig {
        var config = PresenceConfig()
        config.title = game.name
        config.applicationID = game.id
        config.platform = platform
        config.largeImage = game.iconURL
        config.largeImageText = game.name
        return config
    }
}
