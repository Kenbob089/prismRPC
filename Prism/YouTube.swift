import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Turns a shared YouTube link into a "Watching YouTube" status.
enum YouTube {
    struct Video: Equatable {
        var id: String
        var title: String
        var channel: String
        var seconds: Int?

        var watchURL: String { "https://www.youtube.com/watch?v=\(id)" }
        // 16:9 without the black bars hqdefault has, so a square crop stays clean.
        var thumbnailURL: String { "https://i.ytimg.com/vi/\(id)/mqdefault.jpg" }
    }

    struct BadLink: LocalizedError {
        var errorDescription: String? { "That doesn't look like a YouTube video link." }
    }

    /// Finds the first YouTube link in the text a share sheet hands over.
    static func link(in text: String) -> (id: String, start: Int)? {
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            var raw = String(word)
            if !raw.lowercased().hasPrefix("http") { raw = "https://" + raw }
            guard let parts = URLComponents(string: raw), let host = parts.host?.lowercased() else { continue }
            let path = parts.path.split(separator: "/").map(String.init)
            let items = parts.queryItems ?? []
            func query(_ name: String) -> String? { items.first { $0.name == name }?.value }

            var id: String?
            if host == "youtu.be" {
                id = path.first
            } else if host == "youtube.com" || host.hasSuffix(".youtube.com") {
                if path.first == "watch" {
                    id = query("v")
                } else if path.count >= 2, ["shorts", "live", "embed"].contains(path[0]) {
                    id = path[1]
                }
            }
            if let id, id.count == 11, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
                return (id, offset(query("t") ?? query("start")))
            }
        }
        return nil
    }

    /// A time typed or passed in: "1:02:03", "1m30s", "90", or a link with a time in it.
    static func timestamp(_ raw: String) -> Int? {
        let text = raw.trimmed
        guard !text.isEmpty else { return nil }
        if let found = link(in: text) { return found.start > 0 ? found.start : nil }
        if text.contains(":") {
            let parts = text.split(separator: ":").map { Int($0) }
            guard (2...3).contains(parts.count), parts.allSatisfy({ ($0 ?? -1) >= 0 && ($0 ?? 0) < 100_000 })
            else { return nil }
            return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
        }
        let seconds = offset(text)
        return seconds > 0 ? seconds : nil
    }

    /// "90", "90s" and "1m30s" all mean ninety seconds.
    static func offset(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        var total = 0
        var number = ""
        for character in raw.lowercased() {
            if character.isASCII && character.isNumber {
                number.append(character)
                continue
            }
            let value = Int(number.prefix(6)) ?? 0
            number = ""
            switch character {
            case "h": total += value * 3600
            case "m": total += value * 60
            case "s": total += value
            default: return 0
            }
        }
        return total + (Int(number.prefix(6)) ?? 0)
    }

    /// Video length from the watch page. Nil for live streams or if YouTube changes its page.
    static func length(inPage html: String) -> Int? {
        func capture(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) else { return nil }
            return (1..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: html).map { String(html[$0]) } ?? ""
            }
        }
        if let found = capture(#""lengthSeconds":"(\d{1,6})""#), let seconds = Int(found[0]) {
            return seconds > 0 ? seconds : nil
        }
        if let found = capture(#"itemprop="duration" content="PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?""#) {
            let seconds = (Int(found[0]) ?? 0) * 3600 + (Int(found[1]) ?? 0) * 60 + (Int(found[2]) ?? 0)
            return seconds > 0 ? seconds : nil
        }
        return nil
    }

    static func video(id: String) async throws -> Video {
        struct Embed: Decodable {
            let title: String
            let author_name: String
        }
        var parts = URLComponents(string: "https://www.youtube.com/oembed")!
        parts.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(id)"),
            URLQueryItem(name: "format", value: "json")
        ]
        let embed = try JSONDecoder().decode(Embed.self, from: try await fetch(parts.url!))
        // The length is a bonus: without it the status counts up instead.
        let page = try? await fetch(URL(string: "https://www.youtube.com/watch?v=\(id)")!)
        var seconds = page.flatMap { length(inPage: String(decoding: $0, as: UTF8.self)) }
        if seconds == nil { seconds = await playerLength(id: id) }
        return Video(id: id, title: embed.title, channel: embed.author_name, seconds: seconds)
    }

    /// A second way to get the length, for when the watch page doesn't say.
    private static func playerLength(id: String) async -> Int? {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "videoId": id,
            "context": ["client": ["clientName": "WEB", "clientVersion": "2.20250101.00.00", "hl": "en"]]
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let details = reply["videoDetails"] as? [String: Any],
              let seconds = (details["lengthSeconds"] as? String).flatMap({ Int($0) }),
              seconds > 0 else { return nil }
        return seconds
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        request.setValue("CONSENT=YES+1; SOCS=CAI", forHTTPHeaderField: "Cookie")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw BadLink() }
        return data
    }

    /// `watched` is how many seconds in the viewer already is.
    static func config(for video: Video, watched: Int, appIcon: String?, at now: Date = Date()) -> PresenceConfig {
        var config = PresenceConfig()
        config.title = "YouTube"
        config.activityType = .watching
        config.details = video.title
        config.state = video.channel
        config.largeImage = video.thumbnailURL
        config.largeImageText = "YouTube"
        config.smallImage = appIcon ?? ""
        config.smallImageText = "YouTube"
        if let seconds = video.seconds, seconds - watched > 0 {
            // The whole video, started that long ago, so Discord's bar sits at the right place.
            config.timerMode = .countdown
            config.countdownSeconds = min(seconds, PresenceConfig.maxCountdown)
        } else {
            config.timerMode = .elapsed
        }
        config.timerStartedAt = now.addingTimeInterval(-TimeInterval(watched))
        config.buttons = [PresenceButton(label: "Watch", url: video.watchURL)]
        return config
    }
}
