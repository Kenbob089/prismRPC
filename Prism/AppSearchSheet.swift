import SwiftUI

/// Search the App Store and pick an app to use as a status.
struct AppSearchSheet: View {
    let onPick: (AppInfo) -> Void
    @Environment(\.dismiss) var dismiss
    @State var term = ""
    @State var results: [AppInfo] = []
    @State var loading = false
    @State var failed = false
    @State var recent = PrismStorage.recentApps
    @State var suggested: [AppInfo] = []

    private static let popular = ["YouTube", "TikTok", "Instagram", "Spotify", "Snapchat", "Netflix", "Roblox", "Safari"]

    private func row(_ app: AppInfo) -> some View {
        Button {
            PrismStorage.remember(app)
            onPick(app)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                PresenceArtwork(raw: app.iconURL, side: 48, radius: 11, fallback: "app")
                VStack(alignment: .leading) {
                    Text(app.shortName).foregroundStyle(Color.primary)
                    Text("\(app.activityType.rawValue) · \(app.genre) · \(app.developer)")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    // Looked up once, then cached.
    private func suggest() async {
        for name in Self.popular {
            guard !Task.isCancelled else { return }
            if let found = await AppCatalog.lookup(name), !suggested.contains(where: { $0.id == found.id }) {
                suggested.append(found)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if term.trimmed.count < 2 {
                    if !recent.isEmpty {
                        Section("Recent") { ForEach(recent) { row($0) } }
                    }
                    if !suggested.isEmpty {
                        Section("Suggested") { ForEach(suggested) { row($0) } }
                    }
                } else {
                    ForEach(results) { row($0) }
                }
            }
            .overlay {
                if loading {
                    ProgressView()
                } else if failed {
                    ContentUnavailableView("Couldn't search", systemImage: "wifi.slash",
                                           description: Text("Check your connection and try again."))
                } else if results.isEmpty && (term.trimmed.count >= 2 || (recent.isEmpty && suggested.isEmpty)) {
                    ContentUnavailableView("Find an app", systemImage: "magnifyingglass",
                                           description: Text("Type the name of an app you have."))
                }
            }
            .navigationTitle("Find an app")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $term, placement: .navigationBarDrawer(displayMode: .always), prompt: "App name")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: term) { await search() }
            .task { await suggest() }
        }
    }

    // Restarted on every keystroke; the pause keeps requests to a minimum.
    private func search() async {
        failed = false
        loading = false
        guard term.trimmed.count >= 2 else {
            results = []
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(600))
            loading = true
            let found = try await AppCatalog.search(term)
            try Task.checkCancellation()
            results = found
            loading = false
        } catch {
            if !Task.isCancelled {
                results = []
                loading = false
                failed = true
            }
        }
    }
}
