import SwiftUI

struct PresetEditorView: View {
    @AppStorage(AppearanceKey.compact) var compact = false
    @Environment(DiscordSyncService.self) var syncService
    @Environment(\.dismiss) var dismiss
    @State var draft: PresencePreset

    private static let icons = [
        "sparkles", "music.note", "headphones", "play.rectangle.fill", "film.fill", "safari.fill",
        "gamecontroller.fill", "message.fill", "book.fill", "briefcase.fill", "laptopcomputer",
        "camera.fill", "cart.fill", "dumbbell.fill", "cup.and.saucer.fill", "moon.zzz.fill"
    ]

    init(preset: PresencePreset) {
        _draft = State(initialValue: preset)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: compact ? 8 : 16) {
                    identityCard
                    PresencePreviewCard(config: draft.config)
                    PresenceEditor(config: $draft.config, usesPresets: false)
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { PrismBackground() }
            .navigationTitle("Preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        syncService.upsert(draft)
                        dismiss()
                    }
                    .disabled(draft.name.trimmed.isEmpty)
                }
            }
        }
    }

    private var identityCard: some View {
        GlassCard("Preset", icon: "tag.fill") {
            TextField("Name (used by Shortcuts)", text: $draft.name).prismField()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 8) {
                ForEach(Self.icons, id: \.self) { icon in
                    Button {
                        draft.icon = icon
                    } label: {
                        Image(systemName: icon)
                            .frame(width: 40, height: 40)
                            .background(
                                draft.icon == icon ? Color(hex: draft.colorHex).opacity(0.35) : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            ColorPicker("Color", selection: color, supportsOpacity: false)
            Toggle("Favorite", isOn: $draft.isFavorite).prismToggle()
        }
    }

    private var color: Binding<Color> {
        Binding(
            get: { Color(hex: draft.colorHex) },
            set: { draft.colorHex = $0.hexString }
        )
    }
}
