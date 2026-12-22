import SwiftUI

struct ContentView: View {
    @Environment(DiscordSyncService.self) private var syncService

    var body: some View {
        @Bindable var service = syncService

        NavigationStack {
            Form {
                Section("Discord Connection") {
                    HStack {
                        Circle()
                            .fill(service.isConnected ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 10, height: 10)
                        Text(service.statusMessage)
                            .font(.subheadline)
                    }

                    if let username = service.connectedUsername {
                        LabeledContent("Account", value: username)
                    }

                    if let error = service.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    if service.isConnected {
                        Button("Disconnect", role: .destructive) {
                            service.disconnect()
                        }
                    } else {
                        Button {
                            service.connectDiscord()
                        } label: {
                            if service.isBusy {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text("Connect with Discord")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(service.isBusy)
                    }
                }

                Section("Presence") {
                    TextField("Title", text: $service.activityTitle)
                    TextField("Details", text: $service.activityDetails)
                    TextField("State", text: $service.activityState)

                    Button {
                        Task { await service.syncPresence() }
                    } label: {
                        Label("Sync Presence", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(service.isBusy)

                    if let lastSyncDate = service.lastSyncDate {
                        LabeledContent("Last synced") {
                            Text(lastSyncDate, style: .time)
                        }
                    }
                }

                Section("Configuration") {
                    LabeledContent("Client ID", value: DiscordSyncService.clientID)
                        .font(.footnote.monospaced())
                    LabeledContent("Redirect URI", value: DiscordSyncService.redirectURI)
                        .font(.footnote.monospaced())
                    TextField("Bridge Server URL (https://...)", text: $service.bridgeBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
            }
            .navigationTitle("Prism")
        }
    }
}

#Preview {
    ContentView()
        .environment(DiscordSyncService())
}
