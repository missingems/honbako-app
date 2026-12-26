import SwiftUI

struct HonbakoChaptersSection: View {
    let chapters: [HonbakoChapterSnapshot]
    let isLoading: Bool
    let openingChapterID: ChapterIdentifier?
    let loadError: String?
    let openChapter: (HonbakoChapterSnapshot) -> Void
    let reload: () -> Void

    var body: some View {
        Section("Chapters") {
            if isLoading && chapters.isEmpty {
                ProgressView("Loading chapters")
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else if chapters.isEmpty {
                if let loadError {
                    ContentUnavailableView {
                        Label("Chapters Couldn’t Load", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(loadError)
                    } actions: {
                        retryButton
                    }
                    .accessibilityIdentifier("HonbakoChaptersLoadError")
                } else {
                    ContentUnavailableView(
                        "No chapters available",
                        systemImage: "book.closed",
                        description: Text("This provider has no chapters available for this edition.")
                    )
                    Button("Reload chapters", systemImage: "arrow.clockwise", action: reload)
                }
            } else {
                if let loadError, !isLoading {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(loadError, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        retryButton
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("HonbakoChaptersLoadError")
                }
                ForEach(chapters) { chapter in
                    Button {
                        openChapter(chapter)
                    } label: {
                        HonbakoChapterRow(chapter: chapter, isOpening: openingChapterID == chapter.id)
                    }
                    .buttonStyle(.plain)
                    .disabled(!chapter.canRead)
                }
            }
        }
    }

    private var retryButton: some View {
        Button("Try Again", systemImage: "arrow.clockwise", action: reload)
            .buttonStyle(.bordered)
            .accessibilityIdentifier("HonbakoChaptersRetry")
    }
}
