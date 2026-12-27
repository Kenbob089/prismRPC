import SwiftUI

/// Mimics the activity card on a Discord profile (dark theme).
struct PresencePreviewCard: View {
    let config: PresenceConfig
    @Environment(DiscordSyncService.self) var syncService
    @State var previewStart = Date()
    @AppStorage("prism.roundIcons") var roundIcons = false
    @AppStorage("prism.iconStyle") var iconStyle = "light"
    @AppStorage("prism.presenceStatus") var presence = "online"
    // Read so that the preview redraws after the device changes appearance.
    @Environment(\.scenePhase) var scenePhase
    @State var deviceDark = UIScreen.main.traitCollection.userInterfaceStyle == .dark

    private var showsDarkIcon: Bool {
        guard scenePhase != .background, config.platform == "ios", IconShape.isAppIcon(config.largeImage) else { return false }
        return iconStyle == "dark"
            || (iconStyle == "adaptive" && deviceDark)
    }

    private static let surface = Color(hex: "#111214")
    private static let card = Color(hex: "#1E1F22")
    private static let control = Color(hex: "#3A3C43")
    private static let muted = Color(hex: "#B5BAC1")
    private static let live = Color(hex: "#23A55A")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            profileHeader
            activityCard
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
        .onReceive(NotificationCenter.default.publisher(for: .prismAppearanceChanged)) { _ in
            deviceDark = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        }
        .onChange(of: scenePhase) { _, _ in
            deviceDark = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        }
        .onChange(of: config.timerMode) { _, _ in previewStart = Date() }
        .onChange(of: config.countdownSeconds) { _, _ in previewStart = Date() }
    }

    private var profileHeader: some View {
        HStack(spacing: 10) {
            AsyncImage(url: syncService.avatarURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.fill")
                    .font(.title3)
                    .foregroundStyle(Self.muted)
            }
                .frame(width: 44, height: 44)
                .background(Self.control)
                .clipShape(Circle())
                .id(syncService.avatarURL)
                .overlay(alignment: .bottomTrailing) {
                    Menu {
                        Picker("Status shown here", selection: $presence) {
                            ForEach(PresenceStatus.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                    } label: {
                        StatusDot(status: PresenceStatus(rawValue: presence) ?? .online, ring: Self.surface)
                    }
                    .accessibilityLabel("Status shown in the preview")
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(syncService.connectedUsername ?? "Your name")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(syncService.syncIssue == nil ? "Preview" : "Preview · Not synced")
                    .font(.caption)
                    .foregroundStyle(syncService.syncIssue == nil ? Self.muted : Color.orange)
            }
        }
    }

    private var activityCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text(header)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let symbol = platformSymbol {
                    Image(systemName: symbol)
                        .font(.footnote)
                        .foregroundStyle(Self.muted)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .center, spacing: 14) {
                artwork
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !secondLine.isEmpty {
                        line(secondLine)
                    }
                    if !stateLine.isEmpty {
                        line(stateLine)
                    }
                    if config.timerMode != .off {
                        timer
                            .padding(.top, 4)
                    }
                }
                Spacer(minLength: 0)
            }

            ForEach(config.buttons.filter(\.isValid)) { button in
                if let url = URL(string: button.url.trimmed) {
                    Link(destination: url) {
                        Text(String(button.label.trimmed.prefix(32)))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Self.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .padding(16)
        .background(Self.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color.white.opacity(0.85))
            .lineLimit(1)
    }

    private var name: String {
        config.title.trimmed.isEmpty ? "Prism" : config.title
    }

    /// Consoles and headsets are named on Discord's card; phones and computers aren't.
    private var platformName: String? {
        switch config.platform {
        case "xbox": return "Xbox"
        case "ps5": return "PS5"
        case "ps4": return "PS4"
        case "meta_quest": return "Meta Quest"
        default: return nil
        }
    }

    // Apple's own symbols for these devices.
    private var platformSymbol: String? {
        switch config.platform {
        case "xbox": return "xbox.logo"
        case "ps5", "ps4": return "playstation.logo"
        case "meta_quest": return "visionpro"
        default: return nil
        }
    }

    private var header: String {
        switch config.activityType {
        case .playing: return platformName.map { "Playing on \($0)" } ?? "Playing"
        case .streaming:
            if case .twitch = StreamLink.source(config.streamURL) { return "Streaming on Twitch" }
            if case .youtube = StreamLink.source(config.streamURL) { return "Streaming on YouTube" }
            return "Streaming"
        case .listening: return "Listening to \(name)"
        case .watching: return "Watching \(name)"
        case .competing: return "Competing in \(name)"
        }
    }

    /// Listening cards lead with the track (details); others lead with the name.
    private var leadsWithDetails: Bool {
        config.activityType == .listening && !config.details.trimmed.isEmpty
    }

    private var headline: String { leadsWithDetails ? config.details : name }

    private var secondLine: String { leadsWithDetails ? "" : config.details.trimmed }

    private var stateLine: String {
        var parts: [String] = []
        if !config.state.trimmed.isEmpty { parts.append(config.state) }
        if config.partyEnabled { parts.append("(\(config.partyCurrent) of \(config.partyMax))") }
        return parts.joined(separator: " ")
    }

    private var timer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            timerContent(at: context.date)
        }
    }

    @ViewBuilder
    private func timerContent(at now: Date) -> some View {
        let start = config.timerStartedAt ?? previewStart
        let passed = max(0, Int(now.timeIntervalSince(start)))
        let total = max(1, config.countdownSeconds)

        if config.timerMode == .clock {
            // The hour is always shown, even just after midnight.
            let time = config.clockSeconds(at: now)
            Label(String(format: "%02d:%02d:%02d", time / 3600, time % 3600 / 60, time % 60), systemImage: timerIcon)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(Self.live)
        } else if config.timerMode == .countdown && (config.activityType == .listening || config.activityType == .watching) {
            HStack(spacing: 6) {
                Text(Self.clock(min(passed, total)))
                ProgressView(value: Double(min(passed, total)), total: Double(total))
                    .tint(.white)
                Text(Self.clock(total))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Self.muted)
        } else {
            let text = config.timerMode == .countdown
                ? "\(Self.clock(max(0, total - passed))) left"
                : Self.clock(passed)
            Label(text, systemImage: timerIcon)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(Self.live)
        }
    }

    private var timerIcon: String {
        switch config.activityType {
        case .playing: return "gamecontroller.fill"
        case .streaming: return "dot.radiowaves.left.and.right"
        case .listening: return "music.note"
        case .watching: return "tv.fill"
        case .competing: return "trophy.fill"
        }
    }

    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private var artwork: some View {
        PresenceArtwork(raw: config.largeImage, side: 72,
                        radius: config.platform == "ios" && (config.roundIcon ?? roundIcons) && IconShape.isAppIcon(config.largeImage) ? 16 : 8,
                        fallback: "gamecontroller.fill", dark: showsDarkIcon)
            .overlay(alignment: .bottomTrailing) {
                if !config.smallImage.trimmed.isEmpty {
                    PresenceArtwork(raw: config.smallImage, side: 26, radius: 13, fallback: "circle.fill")
                        .overlay(Circle().strokeBorder(Self.card, lineWidth: 3))
                        .offset(x: 6, y: 6)
                }
            }
    }
}

struct PresenceArtwork: View {
    let raw: String
    let side: CGFloat
    let radius: CGFloat
    let fallback: String
    var dark = false
    @State var image: UIImage?
    @State var failed = false

    private var url: URL? {
        if case .secureURL(let url) = ImageReference(raw) { return url }
        return nil
    }

    var body: some View {
        Group {
            if url != nil {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if failed {
                    placeholder(fallback)
                } else {
                    ProgressView()
                }
            } else {
                placeholder(ImageReference(raw) == .assetKey ? "shippingbox.fill" : fallback)
            }
        }
        .frame(width: side, height: side)
        .background(Color(uiColor: .systemGray4))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        // Runs again whenever the row reappears, so an interrupted load is retried.
        .task(id: "\(raw)|\(dark)") {
            guard let url else { return }
            image = nil
            failed = false
            let loaded = await ImageLoader.load(url, dark: dark)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }

    private func placeholder(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: side * 0.4))
            .foregroundStyle(Color.primary.opacity(0.7))
    }
}
