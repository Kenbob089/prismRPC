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

    var body: some View {
        NavigationStack {
            List {
                if term.trimmed.isEmpty {
                    if !recent.isEmpty {
                        Section("Recent") { ForEach(recent) { row($0) } }
                    }
                    Section("Suggested") { ForEach(GameCatalog.suggestions(in: games)) { row($0) } }
                } else {
                    ForEach(GameCatalog.search(term, in: games)) { row($0) }
                }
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
                } catch {
                    failure = error.localizedDescription
                }
                loading = false
            }
        }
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
                    Text(game.name).foregroundStyle(.primary)
                    if let platform = PresenceConfig.platforms.first(where: { $0.id == game.platform }) {
                        Text(platform.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task {
            // Quest pictures are copied to the server, so only for the one picked.
            if game.iconURL.isEmpty && !game.isQuest { resolved = await GameCatalog.withIcon(game) }
        }
    }
}
