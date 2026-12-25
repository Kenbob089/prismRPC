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
    var cover: String?
    /// The device the game is mainly played on, when that can be told.
    var platform: String?
    /// Found elsewhere for games Discord lists without a picture.
    var fallbackIcon: String?

    private func art(_ hash: String) -> String {
        "https://cdn.discordapp.com/app-icons/\(id)/\(hash).png?size=512"
    }

    var iconURL: String {
        (icon ?? cover).map(art) ?? fallbackIcon ?? ""
    }
}

enum GameCatalog {
    static var source = "https://discord.com/api/v10/applications/detectable"
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    private static var file: URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return folder.appendingPathComponent("prism-games-v2.json")
    }

    struct Unavailable: LocalizedError {
        var errorDescription: String? { "Couldn't get Discord's game list. Check your connection." }
    }

    static func decode(_ data: Data) throws -> [Game] {
        struct Item: Decodable {
            let id: String
            let name: String
            var icon: String?
            var cover: String?
            var aliases: [String] = []
            var systems: [String] = []
            var distributors: [String] = []
            var platforms: [Int] = []

            enum Keys: String, CodingKey {
                case id, name, icon, icon_hash, cover_image, cover_image_hash, aliases
                case executables, third_party_skus, platforms
            }
            struct Executable: Decodable { let os: String? }
            struct SKU: Decodable { let distributor: String? }

            // Only the ID and name are essential; the rest may be missing or change shape.
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                id = try c.decode(String.self, forKey: .id)
                name = try c.decode(String.self, forKey: .name)
                func text(_ key: Keys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
                icon = text(.icon_hash) ?? text(.icon)
                cover = text(.cover_image_hash) ?? text(.cover_image)
                aliases = (try? c.decode([String].self, forKey: .aliases)) ?? []
                systems = ((try? c.decode([Executable].self, forKey: .executables)) ?? []).compactMap(\.os)
                distributors = ((try? c.decode([SKU].self, forKey: .third_party_skus)) ?? []).compactMap(\.distributor)
                platforms = (try? c.decode([Int].self, forKey: .platforms)) ?? []
            }
        }
        return try JSONDecoder().decode([Item].self, from: data).map {
            Game(id: $0.id, name: $0.name, icon: $0.icon, aliases: $0.aliases, cover: $0.cover,
                 platform: platform(name: $0.name, systems: $0.systems, distributors: $0.distributors,
                                    platforms: $0.platforms))
        }
    }

    /// Games tied to a console, phone or headset, which Discord's list doesn't say.
    private static let known: [String: String] = [
        "astro bot": "ps5", "gran turismo 7": "ps5", "bloodborne": "ps5", "demon's souls": "ps5",
        "ghost of yotei": "ps5", "halo infinite": "xbox", "forza horizon 5": "xbox",
        "clash of clans": "ios", "clash royale": "ios", "brawl stars": "ios", "pokemon go": "ios",
        "pokémon go": "ios", "subway surfers": "ios", "candy crush saga": "ios", "minion rush": "ios",
        "gorilla tag": "meta_quest", "beat saber": "meta_quest"
    ]

    static func platform(name: String, systems: [String], distributors: [String], platforms: [Int]) -> String? {
        if let match = known[name.lowercased()] { return match }
        // Discord's numbering: 0 desktop, 1 Xbox, 2 PlayStation, 3 iOS, 4 Android, 6 Linux, 7 macOS.
        if !Set(platforms).isDisjoint(with: [0, 6, 7]) || !systems.isEmpty { return "desktop" }
        let numbered = [1: "xbox", 2: "ps5", 3: "ios", 4: "android"]
        if let match = platforms.compactMap({ numbered[$0] }).first { return match }
        if distributors.contains("playstation") { return "ps5" }
        if distributors.contains(where: { $0.hasPrefix("xbox") }) { return "xbox" }
        if distributors.contains("google_play") { return "android" }
        let stores: Set<String> = ["steam", "epic", "battlenet", "gog", "origin", "uplay", "microsoft"]
        return stores.isDisjoint(with: distributors) ? nil : "desktop"
    }

    /// Fills in a picture for a game listed without one: first from Discord, then the App Store.
    static func withIcon(_ game: Game) async -> Game {
        guard game.iconURL.isEmpty else { return game }
        var game = game
        let key = "prism.gameIcon." + game.id
        if let saved = UserDefaults.standard.string(forKey: key) {
            game.fallbackIcon = saved
            return game
        }
        struct Reply: Decodable {
            let icon: String?
            let cover_image: String?
        }
        if let url = URL(string: "https://discord.com/api/v10/applications/\(game.id)/rpc"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let reply = try? JSONDecoder().decode(Reply.self, from: data) {
            game.icon = reply.icon
            game.cover = reply.cover_image
        }
        if game.iconURL.isEmpty { game.fallbackIcon = await AppCatalog.lookup(game.name)?.iconURL }
        if !game.iconURL.isEmpty { UserDefaults.standard.set(game.iconURL, forKey: key); game.fallbackIcon = game.iconURL }
        return game
    }

    static let popular = [
        "Minecraft", "Fortnite", "Roblox", "VALORANT", "League of Legends", "Overwatch 2",
        "Rocket League", "Grand Theft Auto V", "Apex Legends", "Marvel Rivals", "Genshin Impact",
        "Counter-Strike 2"
    ]

    static func suggestions(in games: [Game]) -> [Game] {
        popular.compactMap { wanted in games.first { $0.name.lowercased() == wanted.lowercased() } }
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
