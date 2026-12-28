import SwiftUI
import UIKit

struct PresenceView: View {
    @Environment(DiscordSyncService.self) var syncService
    @AppStorage(AppearanceKey.compact) var compact = false
    @State var newPreset: PresencePreset?
    @AppStorage("prism.roundIcons") var roundIcons = false
    @AppStorage("prism.iconStyle") var iconStyle = "light"

    var body: some View {
        @Bindable var service = syncService

        NavigationStack {
            ScrollView {
                VStack(spacing: compact ? 10 : 16) {
                    powerCard
                    connectionCard
                    if syncService.isConnected { stayCard }
                    PresencePreviewCard(config: service.config)
                    PresenceEditor(config: $service.config) {
                        Task { await syncService.sync() }
                    }
                    iconCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { PrismBackground() }
            .safeAreaInset(edge: .bottom) { actionBar }
            .navigationTitle("Prism")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .sheet(item: $newPreset) { preset in
                PresetEditorView(preset: preset)
                    .prismAppearance()
            }
        }
    }

    private var iconCard: some View {
        let isIOS = syncService.config.platform == "ios"
        return GlassCard("iOS app icons", icon: GlassCardIcon.appTemplate) {
            Toggle("Rounded app icons", isOn: iconToggle($roundIcons, isIOS))
                .prismToggle()
                .disabled(!isIOS)
            IconStylePicker()
                .disabled(!isIOS)
                .opacity(isIOS ? 1 : 0.5)
            Text(isIOS
                 ? "Changes the large image on Discord. Adaptive follows your device's light or dark mode."
                 : "Available when the status shows as played on iOS.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func iconToggle(_ setting: Binding<Bool>, _ isIOS: Bool) -> Binding<Bool> {
        Binding(
            get: { isIOS && setting.wrappedValue },
            set: { value in
                setting.wrappedValue = value
                Task { await syncService.refreshAppearance() }
            }
        )
    }

    private var powerCard: some View {
        GlassCard {
            Toggle(isOn: Binding(
                get: { syncService.enabled },
                set: { on in Task { await syncService.setEnabled(on) } }
            )) {
                Label("Prism status", systemImage: "power")
                    .font(.subheadline.weight(.semibold))
            }
            .prismToggle()
            if !syncService.enabled {
                Text("Off: nothing is shown, and shortcuts do nothing except turning Prism back on.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task { await syncService.togglePause() }
                } label: {
                    Label(syncService.paused ? "Resume status" : "Pause status",
                          systemImage: syncService.paused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                        .prismField()
                }
                .buttonStyle(.plain)
                .disabled(syncService.isBusy || !syncService.isConnected)
                if syncService.paused {
                    Text("Paused: your status is hidden and shortcuts leave it alone. Resume carries on where it stopped.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var connectionCard: some View {
        GlassCard {
            HStack(spacing: 10) {
                if let url = syncService.avatarURL {
                    PresenceArtwork(raw: url.absoluteString, side: 36, radius: 18, fallback: "person.fill")
                } else {
                    Circle()
                        .fill(syncService.isConnected ? Color.green : Color.secondary)
                        .frame(width: 10, height: 10)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(syncService.statusMessage)
                        .font(.subheadline.weight(.semibold))
                    if let date = syncService.lastSyncDate {
                        Text("Last synced \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !syncService.isConnected {
                    Button("Connect") { syncService.connectDiscord() }
                        .buttonStyle(.bordered)
                        .disabled(syncService.isBusy)
                }
            }
            if let issue = syncService.syncIssue {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Not synced", systemImage: "exclamationmark.icloud.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(issue).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let notice = syncService.notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
            }
            if let failed = syncService.shortcutError {
                Label(failed, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = syncService.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private var stayCard: some View {
        GlassCard("Stay online", icon: "clock.arrow.circlepath") {
            HStack {
                Text("Keep status for")
                Spacer()
                Picker("Keep status for", selection: stayMinutes) {
                    ForEach(StayOnline.options, id: \.minutes) { option in
                        Text(option.label).tag(option.minutes)
                    }
                }
                .pickerStyle(.menu)
            }
            if let until = syncService.stayUntil {
                Text("Online until \(until.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline.weight(.semibold))
            }
            if syncService.stayMinutes > 0 && syncService.stayUntil == nil {
                Text("Starts with the next status you send.")
                    .font(.subheadline)
            }
            Text(syncService.stayMinutes == 0
                 ? "Off: Discord drops your status after 20 minutes unless Prism renews it."
                 : "While on, your status and Discord sign-in token are stored on the Prism server, which renews the status for you. Clearing or turning this off deletes them.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var stayMinutes: Binding<Int> {
        Binding(
            get: { syncService.stayMinutes },
            set: { value in Task { await syncService.setStayOnline(minutes: value) } }
        )
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                Task { await syncService.sync() }
            } label: {
                if syncService.isBusy {
                    ProgressView()
                } else {
                    Label("Sync Presence", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .buttonStyle(PrismButtonStyle())
            .disabled(syncService.isBusy || !syncService.isConnected || !syncService.enabled)

            Button {
                syncService.clearPresence()
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .frame(width: 50, height: 50)
                    .prismCircleGlass()
            }
            .disabled(syncService.isBusy || !syncService.isConnected)
            .accessibilityLabel("Clear status")

            Menu {
                Button {
                    Task { await syncService.restorePrevious() }
                } label: {
                    Label("Restore previous status", systemImage: "arrow.uturn.backward")
                }
                .disabled(!syncService.canRestore || !syncService.isConnected)
                Button {
                    newPreset = PresencePreset(
                        name: syncService.config.title,
                        icon: "sparkles",
                        colorHex: "#8E8E93",
                        config: syncService.config
                    )
                } label: {
                    Label("Save as preset", systemImage: "square.and.arrow.down")
                }
                Button {
                    syncService.restartTimer()
                } label: {
                    Label("Restart timer", systemImage: "arrow.counterclockwise")
                }
                .disabled(syncService.config.timerMode == .off)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3.weight(.semibold))
                    .frame(width: 50, height: 50)
                    .prismCircleGlass()
            }
            .accessibilityLabel("More actions")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
