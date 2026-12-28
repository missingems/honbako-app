import SwiftUI

struct HonbakoLibrarySectionView: View {
    let books: [HonbakoBook]
    let openingBookID: String?
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    var tileAppeared: ((HonbakoBook, HonbakoBookSourceAnchor) -> Void)?
    var setRead: ((HonbakoBook, Bool) -> Void)?
    var remove: ((HonbakoBook) -> Void)?
    var editing: HonbakoShelfEditing?
    @Environment(\.honbakoBookTagging) private var tagging

    var body: some View {
        ForEach(books) { book in
            let id = book.presentationID
            HonbakoShelfTile(book: book, isLifted: openingBookID == id, openBook: openBook, tileAppeared: tileAppeared,
                             setRead: setRead, remove: remove, tagging: tagging,
                             isChosen: editing?.isChosen(book.id), choose: { editing?.toggle(book.id) })
                .equatable()
                .id(id)
        }
    }
}

struct HonbakoShelfTile: View, Equatable {
    let book: HonbakoBook
    let isLifted: Bool
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    var tileAppeared: ((HonbakoBook, HonbakoBookSourceAnchor) -> Void)?
    var setRead: ((HonbakoBook, Bool) -> Void)?
    var remove: ((HonbakoBook) -> Void)?
    var tagging: HonbakoBookTagging?
    var isChosen: Bool?
    var choose: () -> Void = {}
    @State private var anchor = HonbakoBookSourceAnchor()

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.isLifted == other.isLifted && one.isChosen == other.isChosen && one.book == other.book && one.tagging?.tags == other.tagging?.tags
            && (one.setRead == nil) == (other.setRead == nil) && (one.remove == nil) == (other.remove == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HonbakoGridCoverTile(book: book, anchor: anchor, openBook: isChosen == nil ? openBook : { _, _ in choose() },
                hasActions: setRead != nil || remove != nil || tagging != nil, isChoosing: isChosen != nil) { menuActions }
                .accessibilityActions { accessibilityActions }
                .accessibilityAddTraits(isChosen == true ? .isSelected : [])
                .overlay {
                    if let isChosen {
                        HonbakoShelfChoice(isChosen: isChosen, toggle: choose).transition(.opacity)
                    }
                }
                .onAppear { tileAppeared?(book, anchor) }
                .opacity(isLifted ? 0 : 1)
            HonbakoShelfBookLabels(book: book)
        }
        .accessibilityHidden(isLifted)
    }

    @ViewBuilder private var menuActions: some View {
        if let tagging {
            HonbakoBookTagsMenu(book: book, tagging: tagging)
            Divider()
        }
        actions
    }

    @ViewBuilder private var accessibilityActions: some View {
        if let tagging {
            Button("Edit Tags…", systemImage: "tag") { tagging.editTags(book) }
        }
        actions
    }

    @ViewBuilder private var actions: some View {
        if let setRead {
            if book.unreadChapterCount > 0 {
                Button("Mark as Read", systemImage: "checkmark.circle") { setRead(book, true) }
            } else {
                Button("Mark as Unread", systemImage: "circle") { setRead(book, false) }
            }
        }
        if let remove {
            Button("Remove from Library", systemImage: "trash", role: .destructive) { remove(book) }
                .tint(.red)
        }
    }
}
