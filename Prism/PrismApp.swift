import SwiftUI

@main
struct PrismApp: App {
    @State private var syncService = DiscordSyncService()

    init() {
        PrismStorage.migrateIconStyle()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(syncService)
                .onOpenURL { url in
                    // The Safari extension's "Open Prism" only needs the app to open.
                    if url.host != "open" { syncService.handleIncomingURL(url) }
                }
        }
    }
}
