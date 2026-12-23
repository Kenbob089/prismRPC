import AppIntents
import SwiftUI
import UIKit

struct AutomationsView: View {
    @Environment(DiscordSyncService.self) var syncService
    @Environment(\.prismAccent) var accent
    @Environment(\.prismOnAccent) var onAccent
    @AppStorage(AppearanceKey.developer) var showDeveloper = false
    @State var copied: String?

    private let openSteps = [
        "Open Shortcuts, go to Automation and tap +.",
        "Choose App, pick the app (for example Spotify) and tick Is Opened.",
        "Select Run Immediately, then tap Next.",
        "Add the action Load Prism Preset and choose a preset.",
        "For closing, repeat with Is Closed and add Clear Discord Presence."
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    setupCard
                    presetLinksCard
                    referenceCard
                }
                .padding(16)
            }
            .background { PrismBackground() }
            .navigationTitle("Automations")
        }
    }

    private var setupCard: some View {
        GlassCard("Setup guide", icon: "list.number") {
            ForEach(Array(openSteps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(onAccent)
                        .frame(width: 22, height: 22)
                        .background(accent, in: Circle())
                    Text(step).font(.subheadline)
                }
            }
            Text("Discord drops a presence after 20 minutes. To renew it, add Keep Prism Presence Alive to other automations, or open Prism.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ShortcutsLink()
        }
    }

    private var presetLinksCard: some View {
        GlassCard("Preset links", icon: "doc.on.doc.fill") {
            Text("The Prism actions run in the background. These links open Prism, so use them for Home Screen buttons rather than app automations.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(syncService.sortedPresets) { preset in
                copyRow(preset.name, value: PrismLink.presetURL(name: preset.name))
            }
            copyRow("Current presence", value: PrismLink.updateURL(for: syncService.config))
            copyRow("Clear presence", value: "prism://clear")
        }
    }

    private var referenceCard: some View {
        GlassCard("URL parameters", icon: "curlybraces") {
            Text("prism://update changes only what you include:")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("title, type, details, state, largeImage, largeImageText, smallImage, smallImageText, timer (none, elapsed, countdown), duration (seconds) or minutes, partyCurrent, partyMax, button1Label, button1URL, button2Label, button2URL")
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    private func copyRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                UIPasteboard.general.string = value
                copied = value
            } label: {
                HStack {
                    Text(label).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: copied == value ? "checkmark" : "doc.on.doc")
                }
                .prismField()
            }
            if showDeveloper {
                Text(value)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }
}
