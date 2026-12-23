import SwiftUI

/// A Discord-style preview of the activity card.
struct PresencePreviewCard: View {
    let config: PresenceConfig
    @AppStorage(AppearanceKey.compact) var compact = false
    @Environment(\.prismAccent) var accent
    @State var previewStart = Date()
    @State var tooltip: String?

    var body: some View {
        GlassCard {
            HStack {
                Label(config.activityType.rawValue.uppercased(), systemImage: typeIcon)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.18), in: Capsule())
                Spacer()
                Text("Preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 14) {
                artwork
                VStack(alignment: .leading, spacing: 3) {
                    Text(config.title.trimmed.isEmpty ? "Prism" : config.title)
                        .font(.headline)
                        .lineLimit(1)
                    if !config.details.trimmed.isEmpty {
                        Text(config.details).font(.subheadline).lineLimit(1)
                    }
                    if !stateLine.isEmpty {
                        Text(stateLine).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    timer
                }
                Spacer(minLength: 0)
            }

            if let tooltip {
                Text(tooltip)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(config.buttons.filter(\.isValid)) { button in
                if let url = URL(string: button.url.trimmed) {
                    Link(destination: url) {
                        Text(String(button.label.trimmed.prefix(32)))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .prismField()
                    }
                }
            }
        }
        .onChange(of: config.timerMode) { _, _ in previewStart = Date() }
        .onChange(of: config.countdownSeconds) { _, _ in previewStart = Date() }
    }

    private var typeIcon: String {
        switch config.activityType {
        case .playing: return "gamecontroller.fill"
        case .listening: return "headphones"
        case .watching: return "eye.fill"
        case .competing: return "trophy.fill"
        }
    }

    private var stateLine: String {
        var parts: [String] = []
        if !config.state.trimmed.isEmpty { parts.append(config.state) }
        if config.partyEnabled { parts.append("(\(config.partyCurrent) of \(config.partyMax))") }
        return parts.joined(separator: " ")
    }

    @ViewBuilder
    private var timer: some View {
        if config.timerMode != .off {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Label(timerText(at: context.date), systemImage: "clock")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(accent)
            }
        }
    }

    private func timerText(at now: Date) -> String {
        let start = config.timerStartedAt ?? previewStart
        let passed = max(0, Int(now.timeIntervalSince(start)))
        if config.timerMode == .countdown {
            return "\(Self.clock(max(0, config.countdownSeconds - passed))) left"
        }
        return "\(Self.clock(passed)) elapsed"
    }

    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private var artwork: some View {
        let side: CGFloat = compact ? 64 : 88
        return ZStack(alignment: .bottomTrailing) {
            PresenceArtwork(raw: config.largeImage, side: side, radius: 16, fallback: "sparkles")
                .onTapGesture { tooltip = config.largeImageText.nilIfBlank }
            if !config.smallImage.trimmed.isEmpty {
                PresenceArtwork(raw: config.smallImage, side: side * 0.36, radius: side * 0.18, fallback: "circle.fill")
                    .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
                    .offset(x: 6, y: 6)
                    .onTapGesture { tooltip = config.smallImageText.nilIfBlank }
            }
        }
    }
}

struct PresenceArtwork: View {
    let raw: String
    let side: CGFloat
    let radius: CGFloat
    let fallback: String
    @Environment(\.prismAccent) var accent

    var body: some View {
        Group {
            if case .secureURL(let url) = ImageReference(raw) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        placeholder("exclamationmark.triangle")
                    default:
                        ProgressView()
                    }
                }
                .id(url)
            } else {
                placeholder(ImageReference(raw) == .assetKey ? "shippingbox.fill" : fallback)
            }
        }
        .frame(width: side, height: side)
        .background(accent.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private func placeholder(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: side * 0.4))
            .foregroundStyle(accent)
    }
}
