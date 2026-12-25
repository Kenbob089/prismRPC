import SwiftUI

struct SettingsView: View {
    @Environment(DiscordSyncService.self) var syncService
    @AppStorage(AppearanceKey.theme) var theme = AppTheme.system.rawValue
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @AppStorage(AppearanceKey.cornerRadius) var cornerRadius = AppearanceKey.defaultRadius
    @AppStorage(AppearanceKey.compact) var compact = false
    @AppStorage(AppearanceKey.developer) var showDeveloper = false
    @AppStorage("prism.darkIcons") var darkIcons = false
    @AppStorage("prism.iconStyle") var iconStyle = "adaptive"
    @AppStorage("prism.richApps") var richApps = false
    @AppStorage("prism.keepCountdowns") var keepCountdowns = false
    @State var minutes = PrismStorage.rotationMinutes
    @State var chosen = Set(PrismStorage.rotationPresets)

    private let swatches = ["mono", "#5865F2", "#0A84FF", "#00B8A9", "#34C759", "#FF9F0A", "#FF375F", "#BF5AF2"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    accountCard
                    appearanceCard
                    statusCard
                    rotationCard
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

            Toggle("Dark app icons", isOn: $darkIcons)
                .prismToggle()
                .onChange(of: darkIcons) { _, _ in Task { await syncService.refreshAppearance() } }
            if darkIcons {
                Picker("Icon style", selection: $iconStyle) {
                    Text("Adaptive").tag("adaptive")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: iconStyle) { _, _ in Task { await syncService.refreshAppearance() } }
            }
            Text("For iOS statuses. Apple doesn't share apps' own dark icons, so Prism makes one and stores it on the Prism server. Adaptive follows your device's appearance each time a status is sent.")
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

    private var statusCard: some View {
        GlassCard("Statuses", icon: "slider.horizontal.3") {
            Toggle("Built-in rich app details", isOn: $richApps).prismToggle()
            Text("Apps like YouTube and Safari get built-in details, with or without a preset. Off: your preset for the app, or just its name and icon.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Toggle("Keep countdowns running", isOn: $keepCountdowns).prismToggle()
            Text("Switching back to a status picks up its countdown where it would be, instead of starting over.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var rotationCard: some View {
        GlassCard("Auto rotation", icon: "arrow.triangle.2.circlepath") {
            Toggle("Rotate presets", isOn: Binding(
                get: { syncService.rotating },
                set: { on in
                    if on {
                        Task { await syncService.startRotation() }
                    } else {
                        syncService.stopRotation()
                    }
                }
            ))
            .prismToggle()
            HStack {
                Text("Every")
                TextField("Minutes", value: $minutes, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .prismField()
                Text("min")
                Stepper("Minutes", value: $minutes, in: 1...1440).labelsHidden()
            }
            .onChange(of: minutes) { _, value in PrismStorage.rotationMinutes = value }
            ForEach(syncService.sortedPresets) { preset in
                let id = preset.id.uuidString
                Button {
                    if chosen.remove(id) == nil { chosen.insert(id) }
                    PrismStorage.rotationPresets = Array(chosen)
                } label: {
                    HStack {
                        Text(preset.name).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: chosen.contains(id) ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
            if let error = syncService.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Text("With Stay online on, the server rotates even when Prism is closed. Without it, only while Prism is open. Sending any other status stops it. Changes apply the next time you turn it on.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var aboutCard: some View {
        GlassCard("How it works", icon: "info.circle.fill") {
            Text("Prism talks to Discord straight from this device. Discord keeps a presence for 20 minutes unless it is renewed, or Stay online is switched on. Activity sharing must be on in Discord's privacy settings.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Why Discord lists extra permissions")
                .font(.subheadline.weight(.semibold))
            Text("Only Discord's Social SDK permission lets an app set your status from a phone, and Discord bundles more into it: seeing and managing your friends list and relationships, reading and updating your activity, activity invites, linking game identities and keeping a live connection. Prism only reads your name and picture and sets or clears your status. With Stay online on, the Prism server holds your sign-in and only uses it for your status.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var developerCard: some View {
        GlassCard("Advanced", icon: "wrench.and.screwdriver.fill") {
            Button("Show welcome setup") { UserDefaults.standard.set(Splash.welcome.rawValue, forKey: Splash.requestKey) }
            Button("Show what's new") { UserDefaults.standard.set(Splash.whatsNew.rawValue, forKey: Splash.requestKey) }
            NavigationLink("Show logs") { LogsView() }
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
