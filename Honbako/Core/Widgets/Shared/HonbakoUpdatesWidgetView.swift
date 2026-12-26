#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import WidgetKit

struct HonbakoUpdatesWidgetView: View {
    let snapshot: HonbakoWidgetSnapshot
    let date: Date
    var large = false

    var body: some View {
        Group {
            if snapshot.hasPro(at: date) {
                VStack(alignment: .leading, spacing: 10) {
                    HonbakoWidgetName(name: "New Chapters")
                    if snapshot.updates.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("All caught up.").font(.headline)
                            Text("New chapters appear after your library checks for updates.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        ViewThatFits(in: .vertical) {
                            rows(large ? 5 : 2, coverHeight: 46)
                            rows(large ? 5 : 2, coverHeight: 36)
                            rows(large ? 3 : 1, coverHeight: 46)
                            rows(1, coverHeight: 36)
                        }
                    }
                    Spacer(minLength: 0)
                    if let checked = snapshot.libraryCheckedAt, large || snapshot.updates.count < 2 {
                        Text("Library updated \(checked.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HonbakoWidgetProPrompt(title: "New chapters", detail: "New chapters in your library.")
            }
        }
        .widgetURL(URL(string: snapshot.hasPro(at: date) ? "honbako://widget/library" : "honbako://widget/pro"))
    }

    private func rows(_ count: Int, coverHeight: CGFloat) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(snapshot.updates.prefix(count))) { book in
                Link(destination: book.chapterURL ?? URL(string: "honbako://widget/library")!) { row(book, coverHeight: coverHeight) }
            }
        }
    }

    private func row(_ book: HonbakoWidgetSnapshot.Book, coverHeight: CGFloat) -> some View {
        HStack(spacing: 12) {
            HonbakoWidgetCover(book: book).frame(width: coverHeight * 2 / 3, height: coverHeight)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                Text(book.chapter ?? String(localized: "New chapter"))
                    .font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("+\(book.updateCount)").font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(HonbakoPalette.accent)
        }
        .accessibilityElement(children: .combine)
    }
}

#endif
