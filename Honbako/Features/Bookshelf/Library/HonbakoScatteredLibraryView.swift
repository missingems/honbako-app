import SwiftUI

struct HonbakoScatteredLibraryView: View {
    let books: [HonbakoBook]
    var isObscured = false
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    @State private var isVisible = false

    var body: some View {
        HonbakoBookPileRepresentable(books: books, isActive: isVisible && !isObscured, openBook: openBook)
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
    }
}
