import SwiftUI

struct HonbakoBookPileRepresentable: UIViewRepresentable {
    let books: [HonbakoBook]
    let isActive: Bool
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void

    func makeUIView(context: Context) -> HonbakoBookPileView { HonbakoBookPileView() }

    func updateUIView(_ view: HonbakoBookPileView, context: Context) {
        view.openBook = openBook
        view.setBooks(books)
        view.setActive(isActive)
    }

    static func dismantleUIView(_ view: HonbakoBookPileView, coordinator: ()) { view.tearDown() }
}
