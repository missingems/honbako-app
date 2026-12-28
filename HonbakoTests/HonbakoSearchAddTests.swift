@testable import Honbako
import Combine
import HonbakoKit
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Adding from a search", .serialized, .sharedStore) struct HonbakoSearchAddTests {
    private struct Screen: View {
        @ObservedObject var store: HonbakoLibraryStore
        @ObservedObject var words: Words
        let opening = HonbakoGridOpeningState()
        let insertion = HonbakoLibraryInsertionState()

        var body: some View {
            HonbakoLibrarySearchView(store: store, opening: opening, insertion: insertion, query: words.query, sourceKey: nil,
                savedIDs: Set(store.library.map(\.id)), openBook: { _, _ in }, importBooks: { _ in })
        }
    }

    private final class Words: ObservableObject { @Published var query = "Quellwort" }

    private actor Runner: HonbakoKit.SourceProvider {
        nonisolated var offersListings: Bool { true }
        let manga: [HonbakoKit.Manga]
        init(_ manga: [HonbakoKit.Manga]) { self.manga = manga }
        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
            .init(entries: manga, hasNextPage: false)
        }
        func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
            .init(entries: manga, hasNextPage: false)
        }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }

    private func marks(in view: UIView) -> [HonbakoAddMarkView] {
        (view as? HonbakoAddMarkView).map { [$0] } ?? view.subviews.flatMap(marks)
    }

    private func window(_ root: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        return window
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<600 where !predicate() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(predicate())
    }

    private func save(_ window: UIWindow, as name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"] else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }

    @Test("The book stays where it was tapped and wears a check; the next search has it under Library")
    func staysAndIsChecked() async throws {
        let key = "search-add-\(UUID().uuidString)"
        let found = (0..<4).map { HonbakoKit.Manga(sourceKey: key, key: "book-\($0)", title: "Quellwort \($0)", chapters: [.init(key: "chapter", language: "en")],
                                                   status: .ongoing) }
        let source = HonbakoKit.Source(key: key, name: "Example", version: 1, languages: ["en"], contentRating: .safe, provider: Runner(found))
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] }, coverPreparer: { _ in })
        let words = Words(), window = try window(Screen(store: store, words: words))
        defer { store.cancelSearch(); window.isHidden = true; window.rootViewController = nil }
        store.search(query: "Quellwort")
        func mark() -> HonbakoAddMarkView? {
            marks(in: window).first { $0.window != nil && $0.accessibilityIdentifier == "Honbako.Add.\(key):book-3" }
        }
        try await wait { !store.isSearching && mark() != nil }
        try await Task.sleep(for: .milliseconds(500))
        let place = try #require(mark().map { $0.convert($0.bounds, to: window) })
        try save(window, as: "search-add-before")

        #expect(mark()?.accessibilityActivate() == true)
        try await wait { store.library.contains { $0.id.sourceKey == key } }
        try await Task.sleep(for: .milliseconds(800))
        try save(window, as: "search-add-after")
        let after = mark()
        #expect(after?.isInLibrary == true && after?.symbol.alpha == 1, "The check is there to see")
        #expect(after.map { $0.convert($0.bounds, to: window) } == place, "And nothing has moved from under the finger")

        words.query = "Quellwort 3"
        try await Task.sleep(for: .milliseconds(500))
        try save(window, as: "search-add-next")
        #expect(mark() == nil, "Now it is one of the reader's own, first under Library")
        for book in store.library where book.id.sourceKey == key { await store.remove(book: book) }
        #expect(!store.library.contains { $0.id.sourceKey == key })
    }

    @Test("While a slow source is asked, the cover shows a spinner")
    func spins() async throws {
        let book = HonbakoBook(manga: .init(sourceKey: "a", key: "1", title: "Quellwort"))
        let window = try window(HonbakoSourceBrowseTile(book: book, openingBookID: nil, insertion: .init(),
            add: { _ in try? await Task.sleep(for: .seconds(2)) }, openBook: { _, _ in }).frame(width: 180))
        defer { window.isHidden = true; window.rootViewController = nil }
        try await wait { marks(in: window).first?.window != nil }
        let mark = try #require(marks(in: window).first)
        #expect(mark.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(600))
        #expect(mark.spinner?.alpha == 1 && mark.symbol.alpha == 0)
        try save(window, as: "search-add-spinner")
        try await Task.sleep(for: .seconds(2))
        #expect(mark.spinner == nil && mark.symbol.alpha == 1)
    }
}
