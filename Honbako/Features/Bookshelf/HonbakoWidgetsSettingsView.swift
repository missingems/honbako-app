import SwiftUI

struct HonbakoWidgetsSettingsView: View {
    @State private var snapshot = HonbakoWidgetSnapshot.read()
    @State private var showingPro = false
    @ScaledMetric(relativeTo: .body) private var previewHeight: CGFloat = 132
    @ScaledMetric(relativeTo: .body) private var updatesPreviewHeight: CGFloat = 150

    var body: some View {
        List {
            Group {
                Section("Free") {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Continue Reading", systemImage: "book.closed")
                            .font(.headline)
                        HonbakoResumeWidgetView(snapshot: snapshot, expanded: true)
                            .frame(height: previewHeight)
                        Text("Small and medium")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    VStack(alignment: .leading, spacing: 12) {
                        HonbakoShelfWidgetView(snapshot: snapshot)
                            .frame(height: previewHeight)
                        Text("Library · Medium and large")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                Section("Included with Pro") {
                    VStack(alignment: .leading, spacing: 12) {
                        HonbakoReadingTimeWidgetView(snapshot: snapshot, date: .now, expanded: true)
                            .frame(height: previewHeight)
                        Text("Reading Time · Small and medium")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    VStack(alignment: .leading, spacing: 12) {
                        HonbakoUpdatesWidgetView(snapshot: snapshot, date: .now)
                            .frame(height: updatesPreviewHeight)
                        Text("New Chapters · Medium and large")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    if !snapshot.hasPro(at: .now) {
                        Button("Get Honbako Pro") { showingPro = true }
                    }
                }
                Section("Add a Widget") {
                    Text("Touch and hold your Home Screen, tap Edit, then Add Widget. Search for Honbako and choose a widget.")
                    Text("Reading Time counts your saved reading sessions. New Chapters updates when Honbako checks your library, so it can lag. Library shows the book you read last first. With Pro, books with new chapters come next.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .honbakoPageTitle(Text("Widgets"))
        .sheet(isPresented: $showingPro) { HonbakoProView(feature: .widgets) }
        .task {
            await HonbakoWidgetPublisher.shared.publish()
            snapshot = .read()
        }
    }
}
