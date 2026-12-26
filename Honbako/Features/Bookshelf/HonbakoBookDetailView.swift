import SwiftUI

struct HonbakoBookDetailView: View {
    @State private var book: HonbakoBook
    @ObservedObject var store: HonbakoLibraryStore
    @State private var chapters: [HonbakoChapterSnapshot] = []
    @State private var isLoadingChapters = true
    @State private var reader: HonbakoReaderSelection?
    @State private var isOpening = false
    @State private var isUpdatingLibrary = false
    @State private var removing: HonbakoBook?
    @State private var chapterLoadGeneration = 0
    @State private var openingChapterID: ChapterIdentifier?
    @State private var readingError: String?
    @State private var chapterLoadError: String?
    @State private var chapterOpenError: String?
    @State private var openingTask: Task<Void, Never>?
    @State private var reloadTask: Task<Void, Never>?
    @State private var showingTags = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(book: HonbakoBook, store: HonbakoLibraryStore) {
        _book = State(initialValue: book)
        self.store = store
    }

    private var isSaved: Bool { store.library.contains { $0.id == book.id } }
    private var isBusy: Bool { isOpening || isUpdatingLibrary }

    var body: some View {
        GeometryReader { geometry in
            Group {
                if #available(iOS 27.1, *), geometry.size.width > geometry.size.height {
                    ArrangementView {
                        ScrollView { overview }
                    } secondary: {
                        List { chapterSection }
                            .listStyle(.insetGrouped)
                            .scrollContentBackground(.hidden)
                    }
                    .arrangementViewStyle(.split.axes(.horizontal))
                } else {
                    List {
                        Section { overview }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        chapterSection
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            Group {
                if reduceTransparency {
                    Color(uiColor: .systemBackground)
                } else {
                    Rectangle().fill(.ultraThinMaterial)
                }
            }
            .ignoresSafeArea()
        }
        .task { await loadDetails() }
        .onReceive(store.$library, perform: updateReadingState)
        .onReceive(NotificationCenter.default.publisher(for: .readingChanged)) { _ in
            if reader == nil && !isLoadingChapters { reloadChapters() }
        }
        .onDisappear(perform: cancelPendingWork)
        .honbakoRemoves($removing, from: store)
        .sheet(isPresented: $showingTags) { HonbakoTagsView(store: store, bookID: book.id) }
        .alert("Chapter Couldn’t Open", isPresented: Binding(
            get: { chapterOpenError != nil }, set: { if !$0 { chapterOpenError = nil } }
        )) {
            Button("general.ok", role: .cancel) { chapterOpenError = nil }
        } message: {
            Text(chapterOpenError ?? "")
        }
        .fullScreenCover(item: $reader, onDismiss: readerClosed) { selection in
            HonbakoReaderScreen(source: selection.source, manga: selection.manga,
                                             chapter: selection.chapter, startPage: selection.startPage)
                .ignoresSafeArea()
        }
    }

    private var overview: some View {
        HonbakoBookOverviewView(
            book: book, isSaved: isSaved, isOpening: isOpening && openingChapterID == nil,
            isUpdatingLibrary: isUpdatingLibrary,
            hasUnfinishedBookmark: book.hasUnfinishedBookmark,
            error: readingError, openReader: openReader, toggleLibrary: toggleLibrary,
            editTags: { showingTags = true }
        )
    }

    private var chapterSection: some View {
        HonbakoChaptersSection(
            chapters: chapters, isLoading: isLoadingChapters,
            openingChapterID: openingChapterID, loadError: chapterLoadError,
            openChapter: openChapter, reload: reloadDetails
        )
    }

    private func loadDetails() async {
        chapterLoadGeneration += 1
        let generation = chapterLoadGeneration
        isLoadingChapters = true
        defer { if generation == chapterLoadGeneration { isLoadingChapters = false } }
        let (updated, error) = await store.fetchDetailsReportingError(for: book)
        guard !Task.isCancelled, generation == chapterLoadGeneration else { return }
        chapterLoadError = error
        book = updated
        let loaded = await store.chapterSnapshots(for: updated)
        guard !Task.isCancelled, generation == chapterLoadGeneration else { return }
        chapters = loaded
    }

    private func reloadDetails() {
        readingError = nil
        chapterLoadError = nil
        HonbakoCoverArtworkLoader.shared.lookAgain(at: [book])
        reloadTask?.cancel()
        reloadTask = Task { await loadDetails() }
    }

    private func reloadChapters() {
        chapterLoadGeneration += 1
        let generation = chapterLoadGeneration
        reloadTask?.cancel()
        reloadTask = Task {
            let loaded = await store.chapterSnapshots(for: book)
            guard !Task.isCancelled, generation == chapterLoadGeneration else { return }
            chapters = loaded
        }
    }

    private func updateReadingState(_ books: [HonbakoBook]) {
        guard let saved = books.first(where: { $0.id == book.id }) else { return }
        book = HonbakoBook(manga: book.manga, chapterLabel: saved.chapterLabel,
                        pageLabel: saved.pageLabel, progress: saved.progress,
                        isInLibrary: true, lastRead: saved.lastRead, bookmark: saved.bookmark,
                        readChapterCount: saved.readChapterCount,
                        volumeCount: saved.volumeCount, itemsAreChapters: saved.itemsAreChapters, formats: saved.formats,
                        lastReadChapter: saved.lastReadChapter, userTags: saved.userTags)
    }

    private func readerClosed() {
        chapterLoadGeneration += 1
        let generation = chapterLoadGeneration
        isLoadingChapters = true
        reloadTask?.cancel()
        reloadTask = Task {
            defer { if generation == chapterLoadGeneration { isLoadingChapters = false } }
            await store.refresh()
            guard !Task.isCancelled, generation == chapterLoadGeneration else { return }
            updateReadingState(store.library)
            let loaded = await store.chapterSnapshots(for: book)
            guard !Task.isCancelled, generation == chapterLoadGeneration else { return }
            chapters = loaded
        }
    }

    private func openReader() {
        guard !isBusy else { return }
        isOpening = true
        readingError = nil
        openingChapterID = nil
        let selectedBook = book
        let opensBookmark = selectedBook.hasUnfinishedBookmark
        openingTask = Task {
            defer { isOpening = false; openingChapterID = nil }
            let selection: HonbakoReaderSelection?
            if opensBookmark { selection = await store.openBookmark(book: selectedBook) }
            else { selection = await store.resume(book: selectedBook) }
            guard let selection, !Task.isCancelled else {
                if !Task.isCancelled { readingError = store.errorMessage ?? String(localized: "No readable chapters are available.") }
                return
            }
            if !isSaved { await store.add(book: book) }
            guard !Task.isCancelled else { return }
            reader = selection
        }
    }

    private func openChapter(_ chapter: HonbakoChapterSnapshot) {
        guard !isBusy, chapter.canRead else { return }
        isOpening = true
        readingError = nil
        chapterOpenError = nil
        openingChapterID = chapter.id
        openingTask = Task {
            defer { isOpening = false; openingChapterID = nil }
            guard let selection = await store.selectChapter(book: book, chapter: chapter.chapter), !Task.isCancelled else {
                if !Task.isCancelled {
                    chapterOpenError = store.operationError ?? String(localized: "This chapter couldn’t be opened.")
                }
                return
            }
            reader = selection
        }
    }

    private func toggleLibrary() {
        guard !isBusy else { return }
        if isSaved { return removing = book }
        isUpdatingLibrary = true
        openingTask = Task {
            defer { isUpdatingLibrary = false }
            await store.add(book: book)
        }
    }

    private func cancelPendingWork() {
        openingTask?.cancel()
        reloadTask?.cancel()
    }
}
