import HonbakoKit
import SwiftUI

struct HonbakoSourceReconnectView: View {
    let sourceID: String
    @Environment(\.dismiss) private var dismiss
    @State private var source: HonbakoKit.Source?
    @State private var loading = true

    var body: some View {
        Group {
            if let source {
                NavigationStack { SourceSettingsView(source: source) }
            } else {
                NavigationStack {
                    waiting.toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton { dismiss() } } }
                }
            }
        }
        .task {
            source = await SavedSource.find(sourceID)?.open()
            loading = false
        }
    }

    private var waiting: some View {
        Group {
            if loading { ProgressView("Opening connection…") }
            else {
                ContentUnavailableView("Connection Unavailable", systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("Reconnect this personal server from Settings, then try again."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
