import SwiftUI
import UIKit

enum AppVersion {
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }
}

enum Splash: String, Identifiable {
    case welcome, whatsNew

    var id: String { rawValue }

    static let requestKey = "prism.splash.request"
    static let seenKey = "prism.splash.seenVersion"

    /// New installs get the welcome setup; updates get the change list.
    static func onLaunch() -> Splash? {
        let defaults = UserDefaults.standard
        guard let seen = defaults.string(forKey: seenKey) else {
            let existing = defaults.object(forKey: PrismStorage.lastSync) != nil
                || defaults.object(forKey: PrismStorage.config) != nil
            return existing ? .whatsNew : .welcome
        }
        return seen == AppVersion.current ? nil : .whatsNew
    }

    static func markSeen() {
        UserDefaults.standard.set(AppVersion.current, forKey: seenKey)
    }
}

private struct SplashRow: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WhatsNewView: View {
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 6) {
                        Text("What's new").font(.largeTitle.bold())
                        Text("Prism \(AppVersion.current)").foregroundStyle(.secondary)
                    }
                    .padding(.top, 36)
                    SplashRow(icon: "xmark.circle", title: "Clear button",
                              text: "One tap removes your status, including one Stay online was still holding.")
                    SplashRow(icon: "square.and.arrow.up", title: "Share straight to Prism",
                              text: "Choose Prism in YouTube's share sheet. No shortcut needed.")
                    SplashRow(icon: "play.rectangle.fill", title: "Videos stay put",
                              text: "A bigger thumbnail, and opening YouTube keeps your video showing.")
                    SplashRow(icon: "app.fill", title: "Rounded app icons",
                              text: "Turn them on in Settings.")
                    SplashRow(icon: "exclamationmark.icloud.fill", title: "Clearer sync problems",
                              text: "Prism now says when a status didn't reach Discord.")
                }
                .padding(24)
            }
            Button("Continue") { dismiss() }
                .buttonStyle(PrismButtonStyle())
                .padding(20)
        }
        .background { PrismBackground() }
    }
}

struct WelcomeView: View {
    @Environment(DiscordSyncService.self) var syncService
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    @State var page = 0
    @State var picking = false
    @State var picked: String?

    private static let pages = 4

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip") { dismiss() }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            ScrollView {
                VStack(spacing: 22) {
                    switch page {
                    case 0: intro
                    case 1: connect
                    case 2: firstStatus
                    default: automate
                    }
                }
                .padding(24)
            }

            HStack(spacing: 8) {
                ForEach(0..<Self.pages, id: \.self) { index in
                    Circle()
                        .fill(Color.primary.opacity(index == page ? 0.9 : 0.25))
                        .frame(width: 8, height: 8)
                }
            }

            HStack(spacing: 12) {
                if page > 0 {
                    Button("Back") { page -= 1 }
                        .padding(.horizontal, 8)
                }
                Button(page == Self.pages - 1 ? "Start using Prism" : "Next") {
                    if page == Self.pages - 1 {
                        dismiss()
                    } else {
                        page += 1
                    }
                }
                .buttonStyle(PrismButtonStyle())
            }
            .padding(20)
        }
        .background { PrismBackground() }
        .sheet(isPresented: $picking) {
            AppSearchSheet { app in
                picked = app.shortName
                syncService.show(app)
            }
            .prismAppearance()
        }
    }

    private func heading(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 52))
                .padding(.top, 12)
            Text(title)
                .font(.title.bold())
                .multilineTextAlignment(.center)
            Text(text)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var intro: some View {
        heading("sparkles", "Welcome to Prism", "Choose what your Discord profile says you're doing.")
        SplashRow(icon: "app.badge", title: "Any app", text: "Name, icon and activity type are filled in for you.")
        SplashRow(icon: "bolt.fill", title: "Automatic", text: "Shortcuts can change your status when you open an app.")
        SplashRow(icon: "square.stack.3d.up.fill", title: "Presets", text: "Save your favourite statuses.")
    }

    @ViewBuilder
    private var connect: some View {
        heading("person.crop.circle.badge.checkmark", "Connect Discord",
                "Sign in with your own account. Prism never sees your password.")
        if syncService.isConnected {
            Label(syncService.statusMessage, systemImage: "checkmark.circle.fill")
                .font(.headline)
        } else {
            Button("Connect with Discord") { syncService.connectDiscord() }
                .buttonStyle(PrismButtonStyle())
                .disabled(syncService.isBusy)
        }
        if let error = syncService.lastError {
            Text(error).font(.footnote).foregroundStyle(.red)
        }
        SplashRow(icon: "eye.fill", title: "Turn on activity sharing",
                  text: "In Discord, open Settings, then Activity Privacy, or your status stays hidden.")
    }

    @ViewBuilder
    private var firstStatus: some View {
        heading("magnifyingglass", "Try your first status",
                "Pick an app, then check your Discord profile. You can do this later.")
        Button("Find an app") { picking = true }
            .buttonStyle(PrismButtonStyle())
            .disabled(!syncService.isConnected)
        if !syncService.isConnected {
            Text("Connect Discord first.").font(.footnote).foregroundStyle(.secondary)
        } else if let picked {
            Text("Sent \(picked). Check your profile.").font(.headline)
        }
    }

    @ViewBuilder
    private var automate: some View {
        heading("bolt.fill", "Make it automatic", "One automation covers as many apps as you like.")
        SplashRow(icon: "1.circle", title: "New automation", text: "In Shortcuts, open Automation, tap +, then choose App.")
        SplashRow(icon: "2.circle", title: "Pick apps", text: "Tick your apps, Is Opened and Run Immediately.")
        SplashRow(icon: "3.circle", title: "Add the action", text: "Add Set Status to App and set its App field to Shortcut Input.")
        Button {
            if let url = URL(string: "shortcuts://") { openURL(url) }
        } label: {
            Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
        }
        Text("The full guide is on the Automations tab.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}
