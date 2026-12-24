import SwiftUI

/// Search Discord's game list and pick one to show.
struct GameSearchSheet: View {
    let onPick: (Game) -> Void
    @Environment(\.dismiss) var dismiss
    @State var term = ""
    @State var games: [Game] = []
    @State var loading = true
    @State var failure: String?

    var body: some View {
        NavigationStack {
            List(GameCatalog.search(term, in: games)) { game in
                Button {
                    onPick(game)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        PresenceArtwork(raw: game.iconURL, side: 44, radius: 10, fallback: "gamecontroller.fill")
                        Text(game.name).foregroundStyle(.primary)
                    }
                }
            }
            .overlay {
                if loading {
                    ProgressView("Getting Discord's games")
                } else if let failure {
                    ContentUnavailableView("No game list", systemImage: "wifi.slash", description: Text(failure))
                } else if term.trimmed.isEmpty {
                    ContentUnavailableView("Find a game", systemImage: "gamecontroller",
                                           description: Text("\(games.count) games Discord recognises."))
                }
            }
            .navigationTitle("Discord games")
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
}
