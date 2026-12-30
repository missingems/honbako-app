import SwiftUI

struct HonbakoLibraryShelvesView: View {
    let shelves: HonbakoLibraryShelves
    let columns: [GridItem]
    let hideFinished: Bool
    let openingBookID: String?
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    var tileAppeared: ((HonbakoBook, HonbakoBookSourceAnchor) -> Void)?
    var setRead: ((HonbakoBook, Bool) -> Void)?
    var remove: ((HonbakoBook) -> Void)?
    var editing: HonbakoShelfEditing?

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: HonbakoVolumeGridLayout.rowSpacing) {
            if !shelves.reading.isEmpty {
                HonbakoLibrarySectionView(books: shelves.reading,
                    openingBookID: openingBookID, openBook: openBook,
                    tileAppeared: tileAppeared, setRead: setRead, remove: remove, editing: editing)
            }
            if !hideFinished, !shelves.finished.isEmpty {
                HonbakoLibrarySectionView(books: shelves.finished,
                    openingBookID: openingBookID, openBook: openBook,
                    tileAppeared: tileAppeared, setRead: setRead, remove: remove, editing: editing)
            }
        }
    }
}
