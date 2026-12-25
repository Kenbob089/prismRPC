import SwiftUI
import UIKit

struct LogsView: View {
    @State var lines = PrismStorage.activityLog
    @State var server: [String] = []

    var body: some View {
        List {
            if !server.isEmpty {
                Section("Stay online server") {
                    ForEach(Array(server.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                }
            }
            if lines.isEmpty {
                Text("Nothing logged yet.")
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.footnote.monospaced())
                    .foregroundStyle(line.contains("Error:") ? Color.red : Color.primary)
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Logs")
        .toolbar {
            Button("Copy all") { UIPasteboard.general.string = (server + lines).joined(separator: "\n") }
            Button("Erase", role: .destructive) {
                PrismStorage.clearLog()
                lines = []
            }
        }
        .onAppear { lines = PrismStorage.activityLog }
        .refreshable {
            lines = PrismStorage.activityLog
            server = await DiscordAPI.shared.serverReport()
        }
        .task { server = await DiscordAPI.shared.serverReport() }
    }
}
