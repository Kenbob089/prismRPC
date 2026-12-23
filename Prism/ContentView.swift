import Combine
import SwiftUI

struct ContentView: View {
    @Environment(DiscordSyncService.self) var syncService
    @Environment(\.scenePhase) var scenePhase

    var body: some View {
        TabView {
            PresenceView()
                .tabItem { Label("Presence", systemImage: "sparkles") }
            PresetsView()
                .tabItem { Label("Presets", systemImage: "square.stack.3d.up.fill") }
            AutomationsView()
                .tabItem { Label("Automations", systemImage: "bolt.fill") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .prismAppearance()
        .task(id: syncService.isConnected) { await syncService.refreshProfile() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                syncService.reload()
            }
        }
        .task(id: scenePhase) {
            // Renew on return, then every 10 minutes while Prism stays open.
            while scenePhase == .active && !Task.isCancelled {
                await syncService.keepAlive()
                try? await Task.sleep(for: .seconds(600))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .prismStoreChanged).receive(on: RunLoop.main)) { _ in
            syncService.reload()
        }
    }
}

#Preview {
    ContentView()
        .environment(DiscordSyncService())
}
