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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                syncService.reload()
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
