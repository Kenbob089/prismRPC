import SwiftUI

struct SettingsView: View {
    @Environment(DiscordSyncService.self) var syncService
    @AppStorage(AppearanceKey.theme) var theme = AppTheme.system.rawValue
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @AppStorage(AppearanceKey.cornerRadius) var cornerRadius = AppearanceKey.defaultRadius
    @AppStorage(AppearanceKey.compact) var compact = false
    @AppStorage(AppearanceKey.developer) var showDeveloper = false
    @AppStorage("prism.roundIcons") var roundIcons = false

    private let swatches = ["mono", "#5865F2", "#0A84FF", "#00B8A9", "#34C759", "#FF9F0A", "#FF375F", "#BF5AF2"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    accountCard
                    appearanceCard
                    aboutCard
                    developerCard
                    Text("Prism \(AppVersion.current) (\(AppVersion.build))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { PrismBackground() }
            .navigationTitle("Settings")
        }
    }

    private var accountCard: some View {
        GlassCard("Discord account", icon: "person.crop.circle.fill") {
            Text(syncService.statusMessage).font(.subheadline)
            if let error = syncService.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if syncService.isConnected {
                Button("Disconnect", role: .destructive) { syncService.disconnect() }
            } else {
                Button("Connect with Discord") { syncService.connectDiscord() }
                    .buttonStyle(PrismButtonStyle())
                    .disabled(syncService.isBusy)
            }
        }
    }

    private var appearanceCard: some View {
        GlassCard("Appearance", icon: "paintpalette.fill") {
            Picker("Theme", selection: $theme) {
                ForEach(AppTheme.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 34))], spacing: 10) {
                ForEach(swatches, id: \.self) { hex in
                    Button {
                        accentHex = hex
                    } label: {
                        Circle()
                            .fill(Color(accent: hex))
                            .frame(width: 32, height: 32)
                            .overlay(Circle().strokeBorder(Color.gray, lineWidth: accentHex == hex ? 4 : 0))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(hex == "mono" ? "Monochrome" : "Accent \(hex)")
                }
            }
            ColorPicker("Custom accent", selection: accent, supportsOpacity: false)

            Toggle("Rounded app icons on Discord", isOn: $roundIcons)
                .prismToggle()
                .onChange(of: roundIcons) { _, _ in Task { await syncService.refreshAppearance() } }
            Text("Gives app icons iOS corners. The Prism server reshapes the icon, so it sees which app it is. If it can't, the normal icon is sent.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Toggle("Liquid Glass", isOn: $liquidGlass).prismToggle()
            Toggle("Compact layout", isOn: $compact).prismToggle()
            VStack(alignment: .leading) {
                Text("Card corner radius: \(Int(cornerRadius))")
                Slider(value: $cornerRadius, in: 8...32, step: 2)
            }
        }
    }

    private var aboutCard: some View {
        GlassCard("How it works", icon: "info.circle.fill") {
            Text("Prism talks to Discord straight from this device. Discord keeps a presence for 20 minutes unless it is renewed, or Stay online is switched on. Activity sharing must be on in Discord's privacy settings.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var developerCard: some View {
        GlassCard("Advanced", icon: "wrench.and.screwdriver.fill") {
            Button("Show welcome setup") { UserDefaults.standard.set(Splash.welcome.rawValue, forKey: Splash.requestKey) }
            Button("Show what's new") { UserDefaults.standard.set(Splash.whatsNew.rawValue, forKey: Splash.requestKey) }
            NavigationLink("Recent activity") {
                List {
                    if PrismStorage.activityLog.isEmpty {
                        Text("Nothing sent yet.")
                    }
                    ForEach(Array(PrismStorage.activityLog.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote.monospacedDigit())
                    }
                }
                .navigationTitle("Recent activity")
            }
            Toggle("Show developer details", isOn: $showDeveloper).prismToggle()
            if showDeveloper {
                detail("Client ID", DiscordAPI.clientID)
                detail("Redirect URI", DiscordAPI.redirectURI)
                detail("Scopes", DiscordAPI.scopes)
                detail("Shortcut URL for current presence", PrismLink.updateURL(for: syncService.config))
            }
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.footnote.monospaced()).textSelection(.enabled)
        }
    }

    private var accent: Binding<Color> {
        Binding(
            get: { Color(accent: accentHex) },
            set: { accentHex = $0.hexString }
        )
    }
}
