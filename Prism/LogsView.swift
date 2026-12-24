import SwiftUI
import UIKit

struct LogsView: View {
    @State var lines = PrismStorage.activityLog

    var body: some View {
        List {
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
            Button("Copy all") { UIPasteboard.general.string = lines.joined(separator: "\n") }
            Button("Erase", role: .destructive) {
                PrismStorage.clearLog()
                lines = []
            }
        }
        .onAppear { lines = PrismStorage.activityLog }
        .refreshable { lines = PrismStorage.activityLog }
    }
}
