import SwiftUI

struct HonbakoBookOverviewView: View {
    let book: HonbakoBook
    let isSaved: Bool
    let isOpening: Bool
    let isUpdatingLibrary: Bool
    let hasUnfinishedBookmark: Bool
    let error: String?
    let openReader: () -> Void
    let toggleLibrary: () -> Void
    var editTags: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HonbakoOpenBookView(book: book)
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
            HonbakoBookInformationView(
                book: book, isSaved: isSaved, isOpening: isOpening, isUpdatingLibrary: isUpdatingLibrary,
                hasUnfinishedBookmark: hasUnfinishedBookmark, error: error,
                openReader: openReader, toggleLibrary: toggleLibrary, editTags: editTags
            )
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 24)
        .padding(.top, 26)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
