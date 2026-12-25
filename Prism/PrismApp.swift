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
                    syncService.handleIncomingURL(url)
                }
        }
    }
}
