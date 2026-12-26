#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import WidgetKit

struct HonbakoResumeWidgetView: View {
    let snapshot: HonbakoWidgetSnapshot
    var expanded = false

    var body: some View {
        if let book = snapshot.resume {
            Group {
                if expanded {
                    HStack(spacing: 16) {
                        HonbakoWidgetCover(book: book)
                        text(of: book) {
                            heading(book, titleLines: 2, showsName: true, showsPlace: true)
                            heading(book, titleLines: 2, showsName: false, showsPlace: true)
                            heading(book, titleLines: 1, showsName: false, showsPlace: true)
                            heading(book, titleLines: 1, showsName: false, showsPlace: false)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HonbakoWidgetCover(book: book).frame(maxHeight: 78)
                        text(of: book) {
                            heading(book, titleLines: 1, showsName: false, showsPlace: true)
                            heading(book, titleLines: 1, showsName: false, showsPlace: false)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Resume \(book.title)")
            .accessibilityValue(place(in: book) ?? "")
            .widgetURL(book.resumeURL)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HonbakoWidgetName(name: "Continue Reading")
                Spacer(minLength: 0)
                Text("No book in progress.").font(.headline)
                Text("Open a book to start reading.").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .widgetURL(URL(string: "honbako://widget/library"))
        }
    }

    private func text(of book: HonbakoWidgetSnapshot.Book, @ViewBuilder headings: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .vertical, content: headings)
                .frame(maxHeight: .infinity, alignment: .top)
            if let progress = book.progress { HonbakoWidgetProgress(progress: progress) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ book: HonbakoWidgetSnapshot.Book, titleLines: Int, showsName: Bool, showsPlace: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsName { HonbakoWidgetName(name: "Continue Reading").padding(.bottom, 4) }
            Text(book.title).font(expanded ? .headline : .subheadline.weight(.semibold)).lineLimit(titleLines)
            if showsPlace, let place = place(in: book) {
                ViewThatFits(in: .horizontal) {
                    Text(place)
                    Text(book.chapter ?? place)
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func place(in book: HonbakoWidgetSnapshot.Book) -> String? {
        let page = book.page.flatMap { $0 > 0 ? String(localized: "Page \($0)") : nil }
        let parts = [book.chapter, page].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

#endif
