import PhotosUI
import SwiftUI
import UIKit

/// The full set of RPC controls, shared by the Presence tab and the preset editor.
struct PresenceEditor: View {
    @State var choosingZone = false
    @Binding var config: PresenceConfig
    var onAppPicked: (() -> Void)? = nil
    /// Off in the preset editor, so one preset isn't filled from another.
    var usesPresets = true
    @State var searchingGames = false
    @State var searching = false
    @FocusState var editingLink: Bool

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
                    // Switch to the device the game is played on.
                    config = GameCatalog.config(for: game, platform: game.platform ?? config.platform)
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
            GlassSegmented(options: PrismActivityType.allCases.map { ($0, $0.rawValue) },
                           selection: $config.activityType)
            if config.activityType == .streaming {
                TextField("Twitch or YouTube link", text: $config.streamURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editingLink)
                    .prismField()
                    // Fill in the rest shortly after the link stops changing.
                    .task(id: config.streamURL) {
                        guard editingLink else { return }
                        try? await Task.sleep(for: .milliseconds(900))
                        guard !Task.isCancelled else { return }
                        var filled = config
                        await StreamLink.fill(&filled, replacing: true)
                        guard !Task.isCancelled, filled.streamURL == config.streamURL else { return }
                        config = filled
                    }
                if StreamLink.source(config.streamURL) == nil {
                    Label("Discord only shows Streaming with a Twitch or YouTube link. Without one it appears as Playing.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("Prism fills in the rest from the link, with a Watch button.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            TextField("Details", text: $config.details).prismField()
            TextField("State", text: $config.state).prismField()
            HStack {
                Text("Members list shows")
                Spacer()
                Picker("Members list shows", selection: $config.statusDisplay) {
                    ForEach(PresenceConfig.statusDisplays, id: \.id) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.menu)
            }
            Text(membersLine)
                .font(.caption)
                .foregroundStyle(.secondary)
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
                let next = AppStatus.config(named: app.shortName, found: app, preset: preset,
                                            useRich: PrismStorage.richApps)
                PrismStorage.remember(app)
                config = next
                onAppPicked?()
            }
            .prismAppearance()
        }
    }

    /// How the status reads beside your name in a server's members list.
    private var membersLine: String {
        let chosen = config.statusDisplay == "details" ? config.details
            : config.statusDisplay == "state" ? config.state : config.title
        let text = chosen.trimmed.isEmpty ? config.title : chosen
        switch config.activityType {
        case .playing: return "Reads as: Playing \(text)"
        case .streaming: return "Reads as: Streaming \(text)"
        case .listening: return "Reads as: Listening to \(text)"
        case .watching: return "Reads as: Watching \(text)"
        case .competing: return "Reads as: Competing in \(text)"
        }
    }

    private var timerCard: some View {
        GlassCard("Timer", icon: "timer") {
            GlassSegmented(options: TimerMode.choices.map { ($0, $0.label) }, selection: timerMode)

            if config.timerMode == .elapsed {
                HStack {
                    Text("Start from")
                    Spacer()
                    Picker("Hours", selection: startHours) {
                        ForEach(0..<100, id: \.self) { Text("\($0) h").tag($0) }
                    }
                    Picker("Minutes", selection: startMinutes) {
                        ForEach(0..<60, id: \.self) { Text("\($0) min").tag($0) }
                    }
                }
                .pickerStyle(.menu)
            }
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
            if config.timerMode == .clock {
                clockSettings
            }
        }
    }

    @ViewBuilder
    private var clockSettings: some View {
        Button {
            choosingZone = true
        } label: {
            HStack {
                Text("Time zone").foregroundStyle(Color.primary)
                Spacer()
                Text(config.clockZone.isEmpty ? "This device (\(ZonePicker.offset("")))"
                     : "\(ZonePicker.name(config.clockZone)) (\(ZonePicker.offset(config.clockZone)))")
                Image(systemName: "chevron.right").font(.footnote)
            }
        }
        .sheet(isPresented: $choosingZone) {
            ZonePicker(zone: $config.clockZone).prismAppearance()
        }
        DatePicker("Time shown", selection: clockTime, displayedComponents: .hourAndMinute)
        if config.clockShift != 0 {
            Button("Use the real time") { config.clockShift = 0 }
        }
        Text("Discord shows it as the elapsed timer, like 14:05:00.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private var clockTime: Binding<Date> {
        Binding(
            get: {
                let seconds = config.clockSeconds()
                return Calendar.current.date(bySettingHour: seconds / 3600, minute: seconds % 3600 / 60,
                                             second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                config.setClock(hour: time.hour ?? 0, minute: time.minute ?? 0)
            }
        )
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
            get: { config.timerMode == .off ? .elapsed : config.timerMode },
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

    private var startHours: Binding<Int> {
        Binding(
            get: { config.elapsedStart / 3600 },
            set: { setStart($0 * 3600 + config.elapsedStart % 3600) }
        )
    }

    private var startMinutes: Binding<Int> {
        Binding(
            get: { config.elapsedStart % 3600 / 60 },
            set: { setStart(config.elapsedStart / 3600 * 3600 + $0 * 60) }
        )
    }

    private func setStart(_ seconds: Int) {
        config.elapsedStart = seconds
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

    @State var picked: PhotosPickerItem?
    @State var uploading = false
    @State var failure: String?
    @State var cropping: CropItem?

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
                PhotosPicker(selection: $picked, matching: .images) {
                    Label(uploading ? "Uploading..." : "Upload from device", systemImage: "square.and.arrow.up")
                        .font(.subheadline)
                }
                .disabled(uploading)
                .onChange(of: picked) { _, item in
                    guard let item else { return }
                    Task { await pick(item) }
                }
                if let failure {
                    Text(failure).font(.caption).foregroundStyle(.red)
                }
                TextField("\(label) hover text", text: $tooltip).prismField()
            }
        }
        .sheet(item: $cropping) { item in
            CropView(image: item.image) { data in
                Task { await send(data) }
            }
            .prismAppearance()
        }
    }

    private func pick(_ item: PhotosPickerItem) async {
        uploading = true
        failure = nil
        defer {
            uploading = false
            picked = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                failure = "Couldn't read that picture."
                return
            }
            guard data.count <= IconStyler.maxUpload else {
                failure = "Pictures must be 5 MB or smaller."
                return
            }
            // Animations can't be cropped without losing the movement.
            if [UInt8](data.prefix(3)) != [0x47, 0x49, 0x46] {
                guard let image = UIImage(data: data) else {
                    failure = "Couldn't read that picture."
                    return
                }
                cropping = CropItem(image: image)
                return
            }
            await send(data)
        } catch {
            failure = error.localizedDescription
        }
    }

    private func send(_ data: Data) async {
        uploading = true
        failure = nil
        defer { uploading = false }
        guard let picture = IconStyler.prepare(data) else {
            failure = "Couldn't read that picture."
            return
        }
        do {
            value = try await DiscordAPI.shared.upload(picture.data, type: picture.type, kind: "user")
        } catch {
            failure = error.localizedDescription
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

/// Every time zone, searchable by city.
private struct ZonePicker: View {
    @Binding var zone: String
    @Environment(\.dismiss) var dismiss
    @State var term = ""

    static func name(_ identifier: String) -> String {
        identifier.replacingOccurrences(of: "_", with: " ")
    }

    /// The zone's distance from GMT today, such as "GMT+5:30".
    static func offset(_ identifier: String) -> String {
        let zone = TimeZone(identifier: identifier) ?? .current
        let minutes = zone.secondsFromGMT() / 60
        guard minutes != 0 else { return "GMT" }
        let sign = minutes < 0 ? "-" : "+"
        let hours = abs(minutes) / 60, rest = abs(minutes) % 60
        return rest == 0 ? "GMT\(sign)\(hours)" : String(format: "GMT%@%d:%02d", sign, hours, rest)
    }

    private var zones: [String] {
        let wanted = term.trimmed.lowercased()
        let all = TimeZone.knownTimeZoneIdentifiers
        return wanted.isEmpty ? all : all.filter {
            Self.name($0).lowercased().contains(wanted) || Self.offset($0).lowercased().contains(wanted)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if term.trimmed.isEmpty { row("", "This device") }
                ForEach(zones, id: \.self) { row($0, Self.name($0)) }
            }
            .navigationTitle("Time zone")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $term, placement: .navigationBarDrawer(displayMode: .always), prompt: "City")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ id: String, _ label: String) -> some View {
        Button {
            zone = id
            dismiss()
        } label: {
            HStack {
                Text(label).foregroundStyle(Color.primary)
                Spacer()
                Text(Self.offset(id)).foregroundStyle(Color.secondary)
                if zone == id { Image(systemName: "checkmark") }
            }
        }
    }
}
