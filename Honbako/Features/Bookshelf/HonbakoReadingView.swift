import SwiftUI

struct HonbakoReadingView: View {
    @ObservedObject var store: HonbakoLibraryStore
    @ObservedObject var visibility: HonbakoLibraryVisibility
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    var findBooks: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    init(store: HonbakoLibraryStore, openBook: @escaping (HonbakoBook, HonbakoBookTransitionSource?) -> Void, visibility: HonbakoLibraryVisibility? = nil, findBooks: (() -> Void)? = nil) {
        self.store = store
        self.visibility = visibility ?? HonbakoLibraryVisibility()
        self.openBook = openBook
        self.findBooks = findBooks
    }

    var body: some View {
        Group {
            if store.library.isEmpty {
                if store.isLoading {
                    ProgressView("Loading library")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("Your library is ready", systemImage: "books.vertical")
                    } description: {
                        Text("Find a manga in Search, then add it to your library. Your books and reading progress will appear here.")
                    } actions: {
                        if let findBooks {
                            Button("Find books", systemImage: "magnifyingglass", action: findBooks)
                                .buttonStyle(.borderedProminent)
                                .tint(HonbakoPalette.action)
                                .foregroundStyle(HonbakoPalette.onAction)
                        }
                    }
                }
            } else if reduceMotion || voiceOverEnabled {
                GeometryReader { geometry in
                    ScrollView {
                        HonbakoBookGrid(books: store.library, width: max(1, geometry.size.width - 32), openBook: openBook)
                            .padding(16)
                    }
                    .refreshable {
                        HonbakoCoverArtworkLoader.shared.lookAgain(at: store.library)
                        await store.refresh()
                    }
                }
            } else {
                HonbakoScatteredLibraryView(books: store.library, isObscured: visibility.isObscured, openBook: openBook)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .task { await store.refresh() }
    }
}
