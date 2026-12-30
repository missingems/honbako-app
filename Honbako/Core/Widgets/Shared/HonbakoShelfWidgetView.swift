#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import WidgetKit

struct HonbakoShelfWidgetView: View {
    let snapshot: HonbakoWidgetSnapshot
    var large = false

    private static let across = 4
    private static let board: CGFloat = 5

    private var rows: Int { large ? 3 : 1 }
    private var books: [HonbakoWidgetSnapshot.Book] { Array((snapshot.shelf ?? []).prefix(rows * Self.across)) }

    var body: some View {
        if books.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HonbakoWidgetName(name: "Library")
                Spacer(minLength: 0)
                Text("No books yet.").font(.headline)
                Text("Books you add to your library stand here.").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .widgetURL(URL(string: "honbako://widget/library"))
        } else {
            VStack(alignment: .leading, spacing: large ? 12 : 8) {
                HonbakoWidgetName(name: "Library")
                ForEach(0..<rows, id: \.self) { shelf($0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .widgetURL(URL(string: "honbako://widget/library"))
        }
    }

    private func shelf(_ row: Int) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<Self.across, id: \.self) { column in
                    if column > 0 { Spacer(minLength: 8) }
                    let place = row * Self.across + column
                    if books.indices.contains(place) {
                        standing(books[place])
                    } else {
                        Color.clear.aspectRatio(2 / 3, contentMode: .fit).accessibilityHidden(true)
                    }
                }
            }
            .padding(.horizontal, large ? 10 : 6)
            .frame(maxHeight: .infinity, alignment: .bottom)
            HonbakoWidgetBoard().frame(height: Self.board)
        }
    }

    private func standing(_ book: HonbakoWidgetSnapshot.Book) -> some View {
        Link(destination: book.resumeURL ?? URL(string: "honbako://widget/library")!) {
            HonbakoWidgetCover(book: book)
                .compositingGroup()
                .shadow(color: .black.opacity(0.22), radius: 2, x: 1, y: 1)
                .overlay(alignment: .bottomTrailing) {
                    if book.updateCount > 0 { HonbakoWidgetCount(count: book.updateCount) }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isLink)
        .accessibilityLabel(book.title)
        .accessibilityValue(news(of: book))
    }

    private func news(of book: HonbakoWidgetSnapshot.Book) -> String {
        switch book.updateCount {
        case ...0: ""
        case 1: String(localized: "1 new chapter")
        default: String(localized: "\(book.updateCount) new chapters")
        }
    }
}

private struct HonbakoWidgetBoard: View {
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if renderingMode == .fullColor {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(LinearGradient(colors: [Self.light, Self.dark], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.18), radius: 2, y: 2)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.35)).accessibilityHidden(true)
        }
    }

    private static let light = Color(red: 0.70, green: 0.56, blue: 0.40)
    private static let dark = Color(red: 0.47, green: 0.36, blue: 0.24)
}

private struct HonbakoWidgetCount: View {
    let count: Int
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let number = Text(count, format: .number).font(.system(size: 11, weight: .bold)).monospacedDigit()
            .padding(.horizontal, 5).padding(.vertical, 2)
        Group {
            if renderingMode == .fullColor {
                number.foregroundStyle(.white).background(Color(red: 0.68, green: 0.13, blue: 0.21), in: .capsule)
            } else {
                number.hidden().background(.white, in: .capsule).overlay { number.blendMode(.destinationOut) }.compositingGroup()
            }
        }
        .padding(3)
        .accessibilityHidden(true)
    }
}

#endif
