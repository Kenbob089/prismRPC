import SwiftUI

/// The full set of RPC controls, shared by the Presence tab and the preset editor.
struct PresenceEditor: View {
    @Binding var config: PresenceConfig
    var onAppPicked: (() -> Void)? = nil
    /// Off in the preset editor, so one preset isn't filled from another.
    var usesPresets = true
    @State var searchingGames = false
    @State var searching = false

    var body: some View {
        activityCard
        timerCard
        partyCard
        imageCard
        buttonCard
    }

    private var activityCard: some View {
        GlassCard("Activity", icon: "text.bubble.fill") {
            Button {
                searching = true
            } label: {
                Label("Find an app", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity)
                    .prismField()
            }
            .buttonStyle(.plain)
            Button {
                searchingGames = true
            } label: {
                Label("Find a Discord game", systemImage: "gamecontroller")
                    .frame(maxWidth: .infinity)
                    .prismField()
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $searchingGames) {
                GameSearchSheet { game in
                    config = GameCatalog.config(for: game, platform: config.platform)
                    onAppPicked?()
                }
                .prismAppearance()
            }
            if !config.applicationID.isEmpty {
                HStack {
                    Text("Posting as a Discord game, so Discord shows its name.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove") { config.applicationID = "" }.font(.caption)
                }
            }
            TextField("App or title", text: $config.title).prismField()
            Picker("Activity type", selection: $config.activityType) {
                ForEach(PrismActivityType.allCases) { type in
                    Text(type.rawValue).tag(type)
                }
            }
            .pickerStyle(.segmented)
            TextField("Details", text: $config.details).prismField()
            TextField("State", text: $config.state).prismField()
            HStack {
                Text("Shows as played on")
                Spacer()
                Picker("Platform", selection: $config.platform) {
                    ForEach(PresenceConfig.platforms, id: \.id) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.menu)
            }
        }
        .sheet(isPresented: $searching) {
            AppSearchSheet { app in
                // Replace every field, just as the Shortcuts action does.
                let preset = usesPresets ? PrismStorage.preset(named: app.shortName) : nil
                var next = AppStatus.config(named: app.shortName, found: app, preset: preset,
                                            useRich: PrismStorage.richApps)
                next.platform = config.platform
                config = next
                onAppPicked?()
            }
            .prismAppearance()
        }
    }

    private var timerCard: some View {
        GlassCard("Timer", icon: "timer") {
            Picker("Timer mode", selection: timerMode) {
                ForEach(TimerMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if config.timerMode == .countdown {
                HStack {
                    Text("Duration")
                    Spacer()
                    Picker("Hours", selection: hours) {
                        ForEach(0..<24, id: \.self) { Text("\($0) h").tag($0) }
                    }
                    Picker("Minutes", selection: minutes) {
                        ForEach(0..<60, id: \.self) { Text("\($0) min").tag($0) }
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private var partyCard: some View {
        GlassCard("Party", icon: "person.2.fill") {
            Toggle("Show party size", isOn: $config.partyEnabled).prismToggle()
            if config.partyEnabled {
                Stepper("In party: \(config.partyCurrent)", value: $config.partyCurrent, in: 1...max(1, config.partyMax))
                Stepper("Party limit: \(config.partyMax)", value: partyMax, in: 1...999)
            }
        }
    }

    private var imageCard: some View {
        GlassCard("Images", icon: "photo.fill") {
            ImageField(label: "Large image", value: $config.largeImage, tooltip: $config.largeImageText)
            Divider()
            ImageField(label: "Small image", value: $config.smallImage, tooltip: $config.smallImageText)
        }
    }

    private var buttonCard: some View {
        GlassCard("Buttons", icon: "link") {
            ForEach($config.buttons) { $button in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Label (max 32)", text: $button.label).prismField()
                        Button(role: .destructive) {
                            let id = button.id
                            config.buttons.removeAll { $0.id == id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Remove button")
                    }
                    TextField("https://…", text: $button.url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .prismField()
                    if !button.isValid {
                        Text("Needs a label and an https link, or it won't be sent.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            if config.buttons.count < PresenceConfig.maxButtons {
                Button {
                    config.buttons.append(PresenceButton())
                } label: {
                    Label("Add button", systemImage: "plus.circle.fill")
                }
            }
        }
    }

    // Changing the timer resets it; it starts again on the next sync.
    private var timerMode: Binding<TimerMode> {
        Binding(
            get: { config.timerMode },
            set: { mode in
                config.timerMode = mode
                config.timerStartedAt = nil
            }
        )
    }

    private var hours: Binding<Int> {
        Binding(
            get: { config.countdownSeconds / 3600 },
            set: { setDuration(hours: $0, minutes: (config.countdownSeconds % 3600) / 60) }
        )
    }

    private var minutes: Binding<Int> {
        Binding(
            get: { (config.countdownSeconds % 3600) / 60 },
            set: { setDuration(hours: config.countdownSeconds / 3600, minutes: $0) }
        )
    }

    private func setDuration(hours: Int, minutes: Int) {
        config.countdownSeconds = max(60, hours * 3600 + minutes * 60)
        config.timerStartedAt = nil
    }

    private var partyMax: Binding<Int> {
        Binding(
            get: { config.partyMax },
            set: { value in
                config.partyMax = value
                config.partyCurrent = min(config.partyCurrent, value)
            }
        )
    }
}

struct ImageField: View {
    let label: String
    @Binding var value: String
    @Binding var tooltip: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PresenceArtwork(raw: value, side: 52, radius: 12, fallback: "photo")
            VStack(alignment: .leading, spacing: 6) {
                TextField("\(label): URL or asset key", text: $value)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .prismField()
                status
                TextField("Tooltip", text: $tooltip).prismField()
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch ImageReference(value) {
        case .empty:
            EmptyView()
        case .secureURL:
            note("Image URL", "checkmark.circle.fill", Color.green)
        case .assetKey:
            note("Discord asset key", "shippingbox.fill", Color.secondary)
        case .insecureURL:
            note("Use https, not http", "exclamationmark.triangle.fill", Color.orange)
        case .invalidURL:
            note("Not a complete https URL or asset key", "exclamationmark.triangle.fill", Color.orange)
        }
    }

    private func note(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(color)
    }
}
