import SwiftUI

struct SettingsView: View {
    @Environment(DiscordSyncService.self) var syncService
    @AppStorage(AppearanceKey.theme) var theme = AppTheme.system.rawValue
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @AppStorage(AppearanceKey.cornerRadius) var cornerRadius = AppearanceKey.defaultRadius
    @AppStorage(AppearanceKey.compact) var compact = false
    @AppStorage(AppearanceKey.developer) var showDeveloper = false
    @AppStorage("prism.richApps") var richApps = false
    @AppStorage("prism.keepCountdowns") var keepCountdowns = false
    @AppStorage("prism.siteDetection") var siteDetection = false
    @State var connecting = false
    @State var connectError: String?
    @Environment(\.openURL) var openURL
    @State var minutes = PrismStorage.rotationMinutes
    @State var chosen = Set(PrismStorage.rotationPresets)

    private let swatches = ["mono", "#5865F2", "#0A84FF", "#00B8A9", "#34C759", "#FF9F0A", "#FF375F", "#BF5AF2"]

    /// Settings also shows the handle after the display name.
    private var accountStatus: String {
        let status = syncService.statusMessage
        guard status.hasPrefix("Connected as "),
              let handle = PrismStorage.profile?.username else { return status }
        return "\(status) (@\(handle))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: compact ? 8 : 16) {
                    accountCard
                    appearanceCard
                    statusCard
                    rotationCard
                    websiteCard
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
        GlassCard("Discord account", icon: "person.crop.circle.fill", folding: false) {
            Text(accountStatus).font(.subheadline)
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
            GlassSegmented(options: AppTheme.allCases.map { ($0.rawValue, $0.label) }, selection: $theme)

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

            Text("App icon style")
                .font(.subheadline.weight(.semibold))
            IconStylePicker()
            Text("For iOS statuses. Apple doesn't share apps' own dark icons, so Prism makes one. Adaptive follows your device's light or dark mode, and updates when you open Prism. To switch while it's closed, add Keep Prism Presence Alive to a sunrise and sunset automation in Shortcuts.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Toggle("Liquid Glass", isOn: $liquidGlass).prismToggle()
            Toggle("Compact layout", isOn: $compact).prismToggle()
                .onChange(of: compact) { _, on in
                    // Keep this card open, so the switch doesn't vanish under your finger.
                    if on { UserDefaults.standard.set(true, forKey: GlassCardIcon.openKey("Appearance")) }
                }
            Text("Closes each section until you tap its title.")
                .font(.footnote)
                .foregroundStyle(.secondary)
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

    private var websiteCard: some View {
        GlassCard("Website detection", icon: "safari.fill") {
            Toggle("Show the website I'm on (Safari)", isOn: $siteDetection)
                .prismToggle()
                .onChange(of: siteDetection) { _, on in
                    // The server is what changes the status, so this needs Stay online.
                    let minutes = on && syncService.stayMinutes == 0 ? 1440 : syncService.stayMinutes
                    Task { await syncService.setStayOnline(minutes: minutes) }
                }
            if siteDetection {
                Button(connecting ? "Connecting..." : "Connect Safari") { connectSafari() }
                    .buttonStyle(PrismButtonStyle())
                    .disabled(connecting || !syncService.isConnected)
                if let connectError {
                    Text(connectError).font(.footnote).foregroundStyle(.red)
                }
                Text("First time: in the iOS Settings app, open Apps, Safari, Extensions, turn on Prism Websites and allow it on all websites. Then tap Connect Safari and choose OK on the page that opens. It only needs doing once.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Websites show while Stay online is on and Prism has a status up. Turning this on switches Stay online to 24 hours if it was off.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("The site's name (like example.com) goes to the Prism server and shows on Discord, and Google supplies the site's little icon. Private tabs are left out. Your usual status returns 10 minutes after you stop.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func connectSafari() {
        connecting = true
        connectError = nil
        Task {
            do {
                openURL(try await DiscordAPI.shared.safariConnectURL())
            } catch {
                connectError = error.localizedDescription
            }
            connecting = false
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
