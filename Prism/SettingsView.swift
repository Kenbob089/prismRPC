import SwiftUI

struct SettingsView: View {
    @Environment(DiscordSyncService.self) var syncService
    @AppStorage(AppearanceKey.theme) var theme = AppTheme.system.rawValue
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @AppStorage(AppearanceKey.cornerRadius) var cornerRadius = AppearanceKey.defaultRadius
    @AppStorage(AppearanceKey.compact) var compact = false
    @AppStorage(AppearanceKey.developer) var showDeveloper = false

    private let swatches = ["mono", "#5865F2", "#0A84FF", "#00B8A9", "#34C759", "#FF9F0A", "#FF375F", "#BF5AF2"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    accountCard
                    appearanceCard
                    aboutCard
                    developerCard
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

            Toggle("Liquid Glass", isOn: $liquidGlass).prismToggle()
            Toggle("Compact layout", isOn: $compact).prismToggle()
            VStack(alignment: .leading) {
                Text("Card corner radius: \(Int(cornerRadius))")
                Slider(value: $cornerRadius, in: 8...32, step: 2)
            }
        }
    }

    private var aboutCard: some View {
        GlassCard("About syncing", icon: "info.circle.fill") {
            Text("Prism saves your presence to your bridge server. To show it on your Discord profile, run the Prism Companion on a PC with Discord open.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var developerCard: some View {
        @Bindable var service = syncService

        return GlassCard("Advanced", icon: "wrench.and.screwdriver.fill") {
            Toggle("Show developer details", isOn: $showDeveloper).prismToggle()
            if showDeveloper {
                detail("Client ID", DiscordSyncService.clientID)
                detail("Redirect URI", DiscordSyncService.redirectURI)
                Text("Bridge server URL").font(.caption).foregroundStyle(.secondary)
                TextField("https://…", text: $service.bridgeBaseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .prismField()
                Button("Reset to default bridge") {
                    service.bridgeBaseURL = PrismStorage.defaultBridgeURL
                }
                detail("Shortcut URL for current presence", PrismLink.updateURL(for: service.config))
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
