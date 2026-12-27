import AppIntents
import SwiftUI
import UIKit

private struct Recipe: Identifiable {
    let id: String
    let title: String
    let summary: String
    let steps: [String]
    var link: String? = nil

    static let all = [
        Recipe(id: "any", title: "1. Show whatever app you open", summary: "Start here. One automation covers many apps.", steps: [
            "Tap Open Shortcuts below, go to Automation, then tap +.",
            "Choose App, then Choose, and tick every app you want shown.",
            "Tick Is Opened only, select Run Immediately, then tap Next and New Blank Automation.",
            "Search for Prism and add Set Status to App.",
            "Tap the App field in that action and choose Shortcut Input.",
            "Tap Done. Open one of those apps to try it."
        ]),
        Recipe(id: "close", title: "2. Clear it when you leave", summary: "Optional.", steps: [
            "Make another App automation with the same apps.",
            "Tick Is Closed only and select Run Immediately.",
            "Add Clear Discord Presence, then set Only If Showing to Shortcut Input.",
            "Leaving the app to check Discord also counts as closing it. Skip this automation if you want the status to stay."
        ]),
        Recipe(id: "alive", title: "3. Keep it past 20 minutes", summary: "Optional. Stay online is the better way.", steps: [
            "Better option: on the Presence tab, set Stay online to how long you want. The Prism server then keeps your status going, with no extra automation.",
            "Without Stay online: in an automation for another event, such as Charger or Wi-Fi, add Keep Prism Presence Alive.",
            "Don't put it before Set Status to App, which already renews."
        ]),
        Recipe(id: "custom", title: "4. Custom text for an app", summary: "No extra automation needed.", steps: [
            "In the Presets tab, make a preset with exactly the app's name.",
            "Set its details, buttons, images or activity type.",
            "Set Status to App now uses your preset for that app."
        ]),
        Recipe(id: "youtube", title: "5. Share a YouTube video", summary: "No setup needed.", steps: [
            "In YouTube, tap Share on a video, then More to open the full share sheet.",
            "Choose Prism. If it isn't there, scroll the app row to More and turn Prism on.",
            "Prism opens and sends the video, then you can switch back.",
            "Opening YouTube again keeps the video status until the video would have ended.",
            "The countdown can't see pauses or skips.",
            "A link with a time in it starts from that time.",
            "Prefer a shortcut? Add the ready-made one below. It only connects to a Prism installed with the same signing ID as the one it was made on."
        ], link: "https://www.icloud.com/shortcuts/b282e21b45f84bc3aa7fb74e7e5adb76")
    ]
}

struct AutomationsView: View {
    @AppStorage(AppearanceKey.compact) var compact = false
    @Environment(DiscordSyncService.self) var syncService
    @Environment(\.prismAccent) var accent
    @Environment(\.prismOnAccent) var onAccent
    @Environment(\.openURL) var openURL
    @AppStorage(AppearanceKey.developer) var showDeveloper = false
    @AppStorage("prism.setup.done") var done = ""
    @State var expanded: String? = "any"
    @State var testing = false
    @State var copied: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: compact ? 8 : 16) {
                    startCard
                    ForEach(Recipe.all) { recipe in
                        recipeCard(recipe)
                    }
                    linksCard
                }
                .padding(16)
            }
            .background { PrismBackground() }
            .navigationTitle("Automations")
            .sheet(isPresented: $testing) {
                AppSearchSheet { app in syncService.show(app) }
                    .prismAppearance()
            }
        }
    }

    private var startCard: some View {
        GlassCard("Before you start", icon: "checklist") {
            Label(syncService.isConnected ? "Discord connected" : "Connect Discord on the Presence tab",
                  systemImage: syncService.isConnected ? "checkmark.circle.fill" : "circle")
                .font(.subheadline)
            Button("Send a test status") { testing = true }
                .disabled(!syncService.isConnected)
            if let error = syncService.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Text("iOS only lets you create automations yourself in Shortcuts, so follow the steps below.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                if let url = URL(string: "shortcuts://") { openURL(url) }
            } label: {
                Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(PrismButtonStyle())
            ShortcutsLink()
        }
    }

    private func recipeCard(_ recipe: Recipe) -> some View {
        let finished = done.split(separator: ",").contains(Substring(recipe.id))
        return GlassCard {
            Button {
                expanded = expanded == recipe.id ? nil : recipe.id
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.title).font(.headline)
                        Text(recipe.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: finished ? "checkmark.circle.fill" : (expanded == recipe.id ? "chevron.up" : "chevron.down"))
                }
                .foregroundStyle(Color.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded == recipe.id {
                ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(onAccent)
                            .frame(width: 22, height: 22)
                            .background(accent, in: Circle())
                        Text(step).font(.subheadline)
                    }
                }
                if let link = recipe.link, let url = URL(string: link) {
                    Link(destination: url) { Label("Add the shortcut", systemImage: "plus.square.on.square") }
                }
                Button(finished ? "Mark as not done" : "I've done this") {
                    var ids = done.split(separator: ",").map(String.init)
                    if finished {
                        ids.removeAll { $0 == recipe.id }
                    } else {
                        ids.append(recipe.id)
                        expanded = nil
                    }
                    done = ids.joined(separator: ",")
                }
                .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var linksCard: some View {
        GlassCard("Home Screen links", icon: "doc.on.doc.fill") {
            Text("These links open Prism and switch status. Tap to copy.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(syncService.sortedPresets) { preset in
                copyRow(preset.name, value: PrismLink.presetURL(name: preset.name))
            }
            copyRow("Clear presence", value: "prism://clear")
        }
    }

    private func copyRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                UIPasteboard.general.string = value
                copied = value
            } label: {
                HStack {
                    Text(label).foregroundStyle(Color.primary)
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
