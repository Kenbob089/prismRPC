import Combine
import SwiftUI

struct ContentView: View {
    @Environment(DiscordSyncService.self) var syncService
    @Environment(\.scenePhase) var scenePhase
    @State var splash: Splash?
    @AppStorage(Splash.requestKey) var requested = ""
    @AppStorage(AppearanceKey.liquidGlass) var liquidGlass = true
    @State var tab = 0

    private static let tabs: [(label: String, icon: String)] = [
        ("Presence", "sparkles"), ("Presets", "square.stack.3d.up.fill"),
        ("Automations", "bolt.fill"), ("Settings", "gearshape.fill")
    ]

    var body: some View {
        TabView(selection: $tab) {
            page(0) { PresenceView() }
            page(1) { PresetsView() }
            page(2) { AutomationsView() }
            page(3) { SettingsView() }
        }
        .prismAppearance()
        .background(AppearanceWatcher { Task { await syncService.appearanceChanged() } })
        .fullScreenCover(item: $splash, onDismiss: { Splash.markSeen() }) { item in
            Group {
                switch item {
                case .welcome: WelcomeView()
                case .whatsNew: WhatsNewView()
                }
            }
            .prismAppearance()
        }
        .onAppear { splash = Splash.onLaunch() }
        .onChange(of: requested) { _, value in
            if let item = Splash(rawValue: value) {
                splash = item
                requested = ""
            }
        }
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

    /// iOS 26 always draws its tab bar as Liquid Glass, so with that switched
    /// off Prism hides it and draws a plain one.
    private func page<Content: View>(_ index: Int, @ViewBuilder content: () -> Content) -> some View {
        content()
            .toolbar(liquidGlass ? .visible : .hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !liquidGlass { plainTabBar }
            }
            .tabItem { Label(Self.tabs[index].label, systemImage: Self.tabs[index].icon) }
            .tag(index)
    }

    private var plainTabBar: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs.indices, id: \.self) { index in
                Button {
                    tab = index
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: Self.tabs[index].icon).font(.system(size: 20))
                        Text(Self.tabs[index].label).font(.caption2)
                    }
                    .foregroundStyle(tab == index ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == index ? .isSelected : [])
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color(.secondarySystemBackground).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider() }
    }
}

/// Reports the device switching between light and dark while Prism is open. It watches
/// the window scene, which Prism's own theme setting doesn't override.
private struct AppearanceWatcher: UIViewRepresentable {
    let changed: () -> Void

    func makeUIView(context: Context) -> WatchingView {
        let view = WatchingView()
        view.changed = changed
        return view
    }

    func updateUIView(_ view: WatchingView, context: Context) { view.changed = changed }

    final class WatchingView: UIView {
        var changed: (() -> Void)?
        private var watching = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard !watching, let scene = window?.windowScene else { return }
            watching = true
            scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: UIWindowScene, _: UITraitCollection) in
                // A moment later, everything reports the new appearance.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    NotificationCenter.default.post(name: .prismAppearanceChanged, object: nil)
                    self?.changed?()
                }
            }
        }
    }
}

extension Notification.Name {
    static let prismAppearanceChanged = Notification.Name("prism.appearanceChanged")
}

#Preview {
    ContentView()
        .environment(DiscordSyncService())
}
