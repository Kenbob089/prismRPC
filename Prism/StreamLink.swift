import Foundation

/// Fills a Streaming status from its Twitch or YouTube link.
enum StreamLink {
    enum Source: Equatable {
        case twitch(String)
        case youtube(String)
    }

    /// The link with https in front, as Discord wants it, or nil if it isn't one.
    static func normalized(_ raw: String) -> String? {
        var text = raw.trimmed
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if text.lowercased().hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        if !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        guard let host = URL(string: text)?.host, host.contains(".") else { return nil }
        return text
    }

    static func source(_ raw: String) -> Source? {
        guard let link = normalized(raw), let url = URL(string: link), let host = url.host?.lowercased() else { return nil }
        if host == "twitch.tv" || host.hasSuffix(".twitch.tv") {
            let parts = url.path.split(separator: "/").map(String.init)
            guard let name = parts.first, !["videos", "directory", "settings"].contains(name.lowercased()),
                  name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
            return .twitch(name)
        }
        return YouTube.link(in: link).map { .youtube($0.id) }
    }

    /// With `replacing`, the link decides the text and picture. Otherwise it only
    /// fills a status that has neither details nor a picture of its own.
    static func fill(_ config: inout PresenceConfig, replacing: Bool) async {
        guard let source = source(config.streamURL), let link = normalized(config.streamURL) else { return }
        guard replacing || (config.details.trimmed.isEmpty && config.largeImage.trimmed.isEmpty) else { return }
        let named = ["", "prism", "twitch", "youtube"].contains(config.title.trimmed.lowercased())

        switch source {
        case .twitch(let name):
            if replacing || named { config.title = "Twitch" }
            config.details = name
            if replacing || config.state.trimmed.isEmpty { config.state = "Live on Twitch" }
            config.largeImage = "https://static-cdn.jtvnw.net/previews-ttv/live_user_\(name.lowercased())-640x360.jpg"
            config.largeImageText = name
        case .youtube(let id):
            guard let video = try? await YouTube.video(id: id) else { return }
            if replacing || named { config.title = "YouTube" }
            config.details = video.title
            if replacing || config.state.trimmed.isEmpty { config.state = video.channel }
            config.largeImage = video.thumbnailURL
            config.largeImageText = "YouTube"
        }

        // A button, so people can actually open the stream.
        let label = "Watch stream"
        config.buttons.removeAll { $0.label == label }
        if config.buttons.count < PresenceConfig.maxButtons {
            config.buttons.insert(PresenceButton(label: label, url: link), at: 0)
        }
    }
}
