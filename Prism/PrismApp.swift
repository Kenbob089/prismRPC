import SwiftUI

@main
struct PrismApp: App {
    @State private var syncService = DiscordSyncService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(syncService)
                .onOpenURL { url in
                    syncService.handleCallbackURL(url)
                }
        }
    }
}
