#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import WidgetKit

struct HonbakoResumeWidgetView: View {
    let snapshot: HonbakoWidgetSnapshot
    var expanded = false
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Group {
            if let book = snapshot.resume {
                if expanded {
                    HStack(spacing: 16) {
                        HonbakoWidgetCover(book: book)
                            .frame(width: 82)
                            .rotationEffect(.degrees(-4))
                            .shadow(color: .black.opacity(0.15), radius: 3, y: 3)
                        VStack(alignment: .leading, spacing: 8) {
                            ViewThatFits(in: .vertical) {
                                heading(book, titleLines: 2, showsPlace: true)
                                heading(book, titleLines: 1, showsPlace: true)
                                heading(book, titleLines: 1, showsPlace: false)
                            }
                            .frame(maxHeight: .infinity, alignment: .top)
                            if let progress = book.progress { progressBar(progress) }
                            resumeLabel
                                .accessibilityLabel("Resume \(book.title)")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ZStack(alignment: .bottomLeading) {
                        HonbakoWidgetCover(book: book)
                        if renderingMode == .fullColor {
                            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                        }
                        Label("Resume", systemImage: "play.fill")
                            .font(.caption2.weight(.semibold))
                            .accessibilityLabel("Resume \(book.title)")
                        .foregroundStyle(.white)
                        .padding(12)
                    }
                    .clipShape(.rect(cornerRadius: 14))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Spacer(minLength: 0)
                    Image(systemName: "book.closed").font(.title)
                    Text("No book in progress.").font(.headline)
                    Text("Open a book to start reading.").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .widgetURL(snapshot.resume?.resumeURL ?? URL(string: "honbako://widget/library"))
    }

    private func heading(_ book: HonbakoWidgetSnapshot.Book, titleLines: Int, showsPlace: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(book.title).font(.headline).foregroundStyle(.primary).lineLimit(titleLines)
            if showsPlace, let place = place(in: book) {
                Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func place(in book: HonbakoWidgetSnapshot.Book) -> String? {
        let page = book.page.flatMap { $0 > 0 ? String(localized: "Page \($0)") : nil }
        let parts = [book.chapter, page].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func progressBar(_ progress: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.16))
                Capsule().fill(renderingMode == .fullColor ? HonbakoPalette.accent : Color.primary)
                    .frame(width: max(3, geometry.size.width * progress))
                    .widgetAccentable()
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private var resumeLabel: some View {
        Label("Resume", systemImage: "play.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(HonbakoPalette.onAction)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(HonbakoPalette.action, in: .capsule)
    }
}

#endif
