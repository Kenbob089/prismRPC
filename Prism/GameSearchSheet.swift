import SwiftUI

/// Search Discord's game list and pick one to show.
struct GameSearchSheet: View {
    let onPick: (Game) -> Void
    @Environment(\.dismiss) var dismiss
    @State var term = ""
    @State var games: [Game] = []
    @State var loading = true
    @State var failure: String?
    @State var recent = PrismStorage.recentGames
    /// The device being shown; nil for all of them.
    @State var device: String?
    @State var devices: [(id: String, label: String)] = []

    @State var itch: [ItchSearch.Result] = []

    private var shown: [Game] { GameCatalog.filter(games, platform: device) }

    var body: some View {
        NavigationStack {
            List {
                if term.trimmed.isEmpty {
                    if let device {
                        Section(devices.first { $0.id == device }?.label ?? "Games") {
                            ForEach(GameCatalog.browse(shown)) { row($0) }
                        }
                    } else if !recent.isEmpty {
                        Section("Recent") { ForEach(recent) { row($0) } }
                    }
                    if device == nil {
                        Section("Suggested") { ForEach(GameCatalog.suggestions(in: games)) { row($0) } }
                    }
                } else {
                    ForEach(GameCatalog.search(term, in: shown)) { row($0) }
                    let more = ItchSearch.games(itch, platform: device)
                    if !more.isEmpty {
                        Section("itch.io") { ForEach(more) { row($0) } }
                    }
                }
            }
            .task(id: term.trimmed) {
                let wanted = term.trimmed
                itch = []
                guard wanted.count >= 3 else { return }
                // Waits for a pause in typing before asking itch.io.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                let found = await ItchSearch.search(wanted)
                if !Task.isCancelled { itch = found }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !devices.isEmpty { filters }
            }
            .overlay {
                if loading {
                    ProgressView("Getting Discord's games")
                } else if let failure {
                    ContentUnavailableView("No game list", systemImage: "wifi.slash", description: Text(failure))
                }
            }
            .navigationTitle("Games")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $term, placement: .navigationBarDrawer(displayMode: .always), prompt: "Game name")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                do {
                    games = try await GameCatalog.load()
                    devices = GameCatalog.platforms(in: games)
                } catch {
                    failure = error.localizedDescription
                }
                loading = false
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", id: nil)
                ForEach(devices, id: \.id) { chip($0.label, id: $0.id) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func chip(_ label: String, id: String?) -> some View {
        Button(label) { device = id }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(device == id ? Color.primary.opacity(0.18) : Color.primary.opacity(0.06), in: Capsule())
            .buttonStyle(.plain)
            .accessibilityAddTraits(device == id ? .isSelected : [])
    }

    private func row(_ game: Game) -> some View {
        GameRow(game: game) { picked in
            PrismStorage.remember(picked)
            onPick(picked)
            dismiss()
        }
    }
}

private struct GameRow: View {
    let game: Game
    let onPick: (Game) -> Void
    @State var resolved: Game?
    @State var picking = false

    private var shown: Game { resolved ?? game }

    var body: some View {
        Button {
            guard !picking else { return }
            picking = true
            Task {
                onPick(await GameCatalog.withIcon(shown))
                picking = false
            }
        } label: {
            HStack(spacing: 12) {
                PresenceArtwork(raw: shown.iconURL, side: 44, radius: 10, fallback: "gamecontroller.fill")
                VStack(alignment: .leading) {
                    Text(game.name).foregroundStyle(Color.primary)
                    if let platform = PresenceConfig.platforms.first(where: { $0.id == game.platform }) {
                        Text(platform.label).font(.caption).foregroundStyle(Color.secondary)
                    }
                }
            }
        }
        .task {
            // Discord lists some games without a picture.
            if game.iconURL.isEmpty && game.isDiscord { resolved = await GameCatalog.withIcon(game) }
        }
    }
}
