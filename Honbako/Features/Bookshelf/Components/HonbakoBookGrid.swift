import SwiftUI

struct HonbakoBookGrid: View {
    let books: [HonbakoBook]
    let width: CGFloat
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: Int {
        if dynamicTypeSize.isAccessibilitySize { return 1 }
        let fitting = max(1, Int((width + 16) / 176))
        return width >= 600 ? max(2, fitting / 2 * 2) : fitting
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: columns),
                  alignment: .leading, spacing: 16) {
            ForEach(books) { book in
                HonbakoBookGridButton(book: book, openBook: openBook)
            }
        }
    }
}
private struct HonbakoBookGridButton: View {
    let book: HonbakoBook
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    @State private var anchor = HonbakoBookSourceAnchor()

    var body: some View {
        Button {
            let source = anchor.view.flatMap { HonbakoBookTransitionSource.capture($0) }
            openBook(book, source)
        } label: {
            HonbakoBookGridCell(book: book)
                .overlay { HonbakoBookSourceView(anchor: anchor).allowsHitTesting(false) }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([book.title, book.author, book.editionLabel, book.chapterLabel, book.pageLabel].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Open book")
    }
}
