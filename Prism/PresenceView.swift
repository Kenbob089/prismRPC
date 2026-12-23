import SwiftUI
import UIKit

struct PresenceView: View {
    @Environment(DiscordSyncService.self) var syncService
    @AppStorage(AppearanceKey.compact) var compact = false
    @State var newPreset: PresencePreset?

    var body: some View {
        @Bindable var service = syncService

        NavigationStack {
            ScrollView {
                VStack(spacing: compact ? 10 : 16) {
                    connectionCard
                    PresencePreviewCard(config: service.config)
                    PresenceEditor(config: $service.config) {
                        Task { await syncService.sync() }
                    }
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
            if let error = syncService.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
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
            .disabled(syncService.isBusy || !syncService.isConnected)

            Menu {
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
                Button(role: .destructive) {
                    syncService.clearPresence()
                } label: {
                    Label("Clear presence", systemImage: "xmark.circle")
                }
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
