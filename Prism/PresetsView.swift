import SwiftUI

struct PresetsView: View {
    @Environment(DiscordSyncService.self) var syncService
    @Environment(\.prismAccent) var accent
    @AppStorage(AppearanceKey.accent) var accentHex = AppearanceKey.defaultAccent
    @State var editing: PresencePreset?
    @State var activated: String?

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let activated {
                        Label("\(activated) loaded", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    if let error = syncService.lastError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    if syncService.presets.isEmpty {
                        ContentUnavailableView("No presets", systemImage: "square.stack.3d.up",
                                               description: Text("Tap + to create one."))
                    }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(syncService.sortedPresets) { preset in
                            card(preset)
                        }
                    }
                }
                .padding(16)
            }
            .background { PrismBackground() }
            .navigationTitle("Presets")
            .task { await syncService.fillPresetIcons() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Blank preset") {
                            editing = PresencePreset(name: "New preset", icon: "sparkles",
                                                     colorHex: "#8E8E93", config: PresenceConfig())
                        }
                        Button("From current presence") {
                            editing = PresencePreset(name: syncService.config.title, icon: "sparkles",
                                                     colorHex: "#8E8E93", config: syncService.config)
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New preset")
                }
            }
            .sheet(item: $editing) { preset in
                PresetEditorView(preset: preset)
                    .prismAppearance()
            }
        }
    }

    private func card(_ preset: PresencePreset) -> some View {
        // Monochrome theme ignores per-preset colors.
        let mono = accentHex == AppearanceKey.defaultAccent
        let color = mono ? Color.primary.opacity(0.12) : Color(hex: preset.colorHex)
        let symbol = mono ? Color.primary : Color(hex: preset.colorHex).readableForeground
        return GlassCard {
            HStack(alignment: .top) {
                if case .secureURL = ImageReference(preset.config.largeImage) {
                    PresenceArtwork(raw: preset.config.largeImage, side: 44, radius: 11, fallback: preset.icon)
                } else {
                    Image(systemName: preset.icon)
                        .font(.title3)
                        .foregroundStyle(symbol)
                        .frame(width: 44, height: 44)
                        .background(color.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Spacer()
                if preset.isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundStyle(Color.primary)
                        .accessibilityLabel("Favorite")
                }
                Menu {
                    actions(preset)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Options for \(preset.name)")
            }
            Button {
                activate(preset)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name).font(.headline).lineLimit(1)
                    Text(preset.config.details.trimmed.isEmpty ? preset.config.activityType.rawValue : preset.config.details)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Label("Activate", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .contextMenu { actions(preset) }
    }

    @ViewBuilder
    private func actions(_ preset: PresencePreset) -> some View {
        Button {
            editing = preset
        } label: {
            Label("Edit", systemImage: "pencil")
        }
        Button {
            syncService.duplicate(preset)
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }
        Button {
            syncService.toggleFavorite(preset)
        } label: {
            Label(preset.isFavorite ? "Unfavorite" : "Favorite", systemImage: preset.isFavorite ? "star.slash" : "star")
        }
        Button(role: .destructive) {
            syncService.delete(preset)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func activate(_ preset: PresencePreset) {
        activated = preset.name
        syncService.activate(preset)
    }
}
