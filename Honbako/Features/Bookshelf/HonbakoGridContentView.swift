import Combine
import SwiftUI

@MainActor
private final class HonbakoShelfMemory: ObservableObject {
    var order = HonbakoGridOrder()
    var outline = HonbakoLibraryShelfOutline.load()
}

struct HonbakoGridContentView: View, Equatable {
    let store: HonbakoLibraryStore
    @ObservedObject var contents: HonbakoShelfContents
    @ObservedObject var opening: HonbakoGridOpeningState
    let insertion: HonbakoLibraryInsertionState
    let editing: HonbakoShelfEditing
    let revealSearch: () -> Void
    var importBooks: ((HonbakoImportPlace) -> Void)?
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    var scrollToTop = 0
    var isOnTop = true
    @StateObject private var memory = HonbakoShelfMemory()
    @State private var shelves = HonbakoLibraryShelves()
    @State private var shown: [HonbakoBook] = []
    @State private var lookahead = HonbakoGridLookahead()
    @State private var removing: HonbakoBook?
    @AppStorage(HonbakoLibraryFormatFilter.storageKey) private var formatChoice = ""
    @AppStorage(HonbakoLibraryTagFilter.storageKey) private var tagChoice = ""
    @AppStorage(HonbakoLibrarySort.storageKey) private var sortChoice = ""
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.honbakoGridPlace) private var place

    private static let topID = "Honbako.Grid.Top"

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.scrollToTop == other.scrollToTop && one.isOnTop == other.isOnTop && (one.importBooks == nil) == (other.importBooks == nil)
    }

    private var isResolvingLibrary: Bool {
        contents.loadState == .loading || (contents.loadState == .loaded && shown.isEmpty && !filteredLibrary.isEmpty)
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = HonbakoVolumeGridLayout(geometry: geometry, accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let columns = layout.gridItems
            let room = max(0, geometry.size.height + geometry.safeAreaInsets.bottom - 44 - (place?.titleHeight ?? 0))
            let _ = lookahead.show(shown, columns: columns.count, screenful: layout.screenful(height: geometry.size.height),
                                   isOnTop: isOnTop && opening.isAtRest)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        ZStack(alignment: .top) {
                            if isResolvingLibrary {
                                HonbakoLibraryLoadingView(outline: memory.outline, columns: columns, availableSize: geometry.size)
                                    .padding(.horizontal, HonbakoVolumeGridLayout.margin)
                                    .transition(.opacity)
                            } else if case .failed(let message) = contents.loadState {
                                failure(message).frame(minHeight: room)
                            } else {
                                VStack {
                                    HonbakoLibraryShelvesView(shelves: shelves, columns: columns,
                                        hideFinished: false, openingBookID: opening.bookID ?? opening.liftedSeriesID,
                                        openBook: openBook, tileAppeared: tileAppeared,
                                        setRead: { book, read in Task { await store.setRead(read, book: book) } },
                                        remove: { removing = $0 }, editing: editing)
                                        .padding(.horizontal, HonbakoVolumeGridLayout.margin)
                                    if shown.isEmpty { emptyMessage.frame(minHeight: room) }
                                }
                                .transition(.opacity)
                            }
                        }
                        .animation(.easeInOut(duration: 0.3), value: isResolvingLibrary)
                        .padding(.top, HonbakoVolumeGridLayout.topMargin)
                        if editing.isOn { Color.clear.frame(height: 60) }
                    }
                    .id(Self.topID)
                }
                .honbakoGoesUnderHeader()
                .onChange(of: scrollToTop) {
                    withAnimation(.easeInOut(duration: 0.3)) { scroll.scrollTo(Self.topID, anchor: .top) }
                }
                .onChange(of: layout.isSplit) {
                    if let book = insertion.firstShown(of: shown, inSource: false) { scroll.scrollTo(book.id, anchor: .top) }
                }
                .contentMargins(.bottom, 32, for: .scrollContent)
                .scrollBounceBehavior(.always, axes: .vertical)
                .scrollDismissesKeyboard(.interactively)
                .accessibilityIdentifier("Honbako.Grid")
                #if DEBUG
                .onAppear { if ProcessInfo.processInfo.environment["HONBAKO_DEBUG_SCROLL_SHELF"] != nil { HonbakoScrollHitchProbe.startIfRequested(after: .seconds(4)) } }
                #endif
                .accessibilityValue(String(localized: "\(shown.count) manga"))
                .onChange(of: opening.returnRequest) {
                    updateLibrary()
                    guard let id = opening.returningBookID else { return }
                    let request = opening.returnRequest
                    Task { @MainActor in
                        await Task.yield()
                        guard opening.returnRequest == request, opening.returningBookID == id else { return }
                        if insertion.revealForReturn(bookID: id) == .unavailable {
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { scroll.scrollTo(id) }
                        }
                        await Task.yield()
                        guard opening.returnRequest == request, opening.returningBookID == id else { return }
                        opening.finishReturnLayout(request: request)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if editing.isOn { HonbakoShelfRemoveButton(editing: editing, store: store).transition(.opacity) }
        }
        .onDisappear { lookahead.leave() }
        .honbakoRemoves($removing, from: store)
        .onAppear(perform: openOnShelf)
        .task { await prepareLibrary() }
        .onChange(of: contents.library) {
            dropMissingTagChoice()
            if store.takeLibraryChangeAnimation() { withAnimation(Self.filterAnimation) { updateLibrary() } }
            else { updateLibrary() }
        }
        .onChange(of: contents.loadState) {
            dropMissingTagChoice()
            updateLibrary()
        }
        .onChange(of: contents.userTags) { dropMissingTagChoice() }
        .onChange(of: formatChoice) { withAnimation(Self.filterAnimation) { updateLibrary() } }
        .onChange(of: tagChoice) { withAnimation(Self.filterAnimation) { updateLibrary() } }
        .onChange(of: sortChoice) { withAnimation(Self.filterAnimation) { updateLibrary() } }
        .onChange(of: opening.bookID) { if opening.bookID == nil { updateLibrary() } }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                Task { await store.refreshIfIdle() }
            }
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.honbakoBigSymbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Library Couldn’t Load").font(.title2.bold())
                Text(message).foregroundStyle(.secondary)
            }
            Button("Try Again", action: retryLoading)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Honbako.Library.LoadError")
    }

    @ViewBuilder private var emptyMessage: some View {
        if let tag, !contents.library.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "No Books Tagged “\(tag)”"), systemImage: "tag")
            } description: {
                format == nil
                    ? Text("Touch and hold a book’s cover, then choose Tags to add it here.")
                    : Text("No books with this tag match the format you chose.")
            } actions: {
                Button("Show All Books", action: showAllBooks)
            }
            .accessibilityIdentifier("Honbako.Library.TagEmpty")
        } else if let format, !contents.library.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "No \(format.title)"), systemImage: format.systemImage)
            } description: {
                Text("Nothing in your library matches this format.")
            } actions: {
                Button("Show All Books", action: showAllBooks)
            }
            .accessibilityIdentifier("Honbako.Library.FormatEmpty")
        } else {
            HonbakoLibraryEmptyView(hasHiddenFinishedBooks: false,
                showFinished: {}, findBooks: revealSearch, importBooks: importBooks)
        }
    }

    private func tileAppeared(_ book: HonbakoBook, _ anchor: HonbakoBookSourceAnchor) {
        insertion.register(anchor, for: book.presentationID)
        lookahead.appeared(book.id)
    }

    private var format: HonbakoBookFormat? { HonbakoBookFormat(rawValue: formatChoice) }
    private var tag: String? { contents.tag(for: tagChoice) }
    private var filteredLibrary: [HonbakoBook] { contents.library.filtered(by: format).filtered(byTag: tag) }
    private static let filterAnimation = Animation.smooth(duration: 0.35)

    private func dropMissingTagChoice() {
        if contents.loadState == .loaded, !tagChoice.isEmpty, tag == nil { tagChoice = "" }
    }

    private func showAllBooks() {
        withAnimation(Self.filterAnimation) {
            formatChoice = ""
            tagChoice = ""
        }
    }

    private func openOnShelf() {
        guard shown.isEmpty else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            store.openOnLastShelf()
            updateLibrary()
        }
    }

    private func prepareLibrary() async {
        updateLibrary()
        await store.refreshIfIdle()
        updateLibrary()
    }

    private func retryLoading() {
        Task { await store.refresh() }
    }

    private func updateLibrary() {
        guard contents.loadState == .loaded else { return }
        guard !(opening.isPreparingReturn && opening.returnLayoutComplete),
              opening.bookID == nil || opening.returningBookID != nil else { return }
        let books = memory.order.books(catalog: [], library: contents.library).filtered(by: format).filtered(byTag: tag)
        let next = HonbakoLibraryShelves(books: books, stableIDs: memory.order.identifiers,
            sort: HonbakoLibrarySort(rawValue: sortChoice) ?? .newChapters)
        if next != shelves {
            shelves = next
            shown = next.reading + next.finished
            editing.keep(shown)
            if contents.library.isEmpty { editing.end() }
        }
        let current = HonbakoLibraryShelfOutline(shelves: next)
        if current != memory.outline {
            memory.outline = current
            current.save()
        }
    }
}
