import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Games on itch.io. It has no open search service, so this reads its search page,
/// and finds nothing if the page ever changes shape.
enum ItchSearch {
    struct Result: Equatable {
        let id: String
        let name: String
        let image: String
        /// Prism's device ids, best first. Browser games count as desktop.
        let platforms: [String]
    }

    static func search(_ term: String) async -> [Result] {
        var address = URLComponents(string: "https://itch.io/search")!
        address.queryItems = [URLQueryItem(name: "q", value: term)]
        guard let url = address.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return results(in: String(decoding: data, as: UTF8.self))
    }

    static func results(in page: String) -> [Result] {
        // Each game's block starts with its number.
        page.components(separatedBy: "data-game_id=\"").dropFirst().compactMap { block in
            let id = String(block.prefix { $0.isNumber })
            guard !id.isEmpty,
                  let title = first(#"class="title game_link"[^>]*>([^<]+)<"#, in: block) else { return nil }
            let image = first(#"data-lazy_src="(https://[^"]+)""#, in: block) ?? ""
            var platforms: [String] = []
            if block.contains("Download for Android") { platforms.append("android") }
            if block.contains("Download for iOS") { platforms.append("ios") }
            if ["Download for Windows", "Download for macOS", "Download for Linux", "web_flag"]
                .contains(where: block.contains) {
                platforms.insert("desktop", at: 0)
            }
            return Result(id: id, name: plain(title), image: image, platforms: platforms)
        }
    }

    /// Results as games, for one device or all of them.
    static func games(_ results: [Result], platform: String?) -> [Game] {
        results.compactMap { result in
            if let platform, !result.platforms.contains(platform) { return nil }
            return Game(id: "itch:\(result.id)", name: result.name, aliases: [],
                        platform: platform ?? result.platforms.first, fallbackIcon: result.image)
        }
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func plain(_ text: String) -> String {
        let entities = ["&quot;": "\"", "&#039;": "'", "&#39;": "'", "&lt;": "<", "&gt;": ">", "&amp;": "&"]
        return ["&quot;", "&#039;", "&#39;", "&lt;", "&gt;", "&amp;"]
            .reduce(text) { $0.replacingOccurrences(of: $1, with: entities[$1]!) }
            .trimmed
    }
}
