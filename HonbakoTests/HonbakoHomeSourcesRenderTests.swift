@testable import Honbako
import HonbakoKit
import SwiftUI
import Testing
import UIKit

private actor HomeSampleRunner: HonbakoKit.SourceProvider {
    nonisolated var offersListings: Bool { true }
    let books: [HonbakoKit.Manga]
    init(books: [HonbakoKit.Manga]) { self.books = books }

    func availableListings() async throws -> [HonbakoKit.Listing] {
        [.init(id: "popular", name: String(localized: "Popular")), .init(id: "latest", name: String(localized: "Latest"))]
    }

    func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
        guard page == 1 else { return .init(entries: [], hasNextPage: false) }
        return .init(entries: listing.id == "latest" ? books.reversed() : books, hasNextPage: true)
    }

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        .init(entries: page == 1 ? books : [], hasNextPage: false)
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
}

@MainActor
@Suite(.serialized)
struct HonbakoHomeSourcesRenderTests {
    private static let phone = CGSize(width: 402, height: 874)

    private static func hasWash(_ image: UIImage) -> Bool {
        guard let top = image.honbakoPixel(x: 0.5, y: 0.01) else { return false }
        return abs(top.0 - top.1) + abs(top.1 - top.2) + abs(top.0 - top.2) > 0.03
    }

    private func library(recent: Int) throws -> [HonbakoBook] {
        try HonbakoSampleBooks.all().enumerated().map { index, manga in
            HonbakoBook(manga: manga, isInLibrary: true,
                        lastRead: index == recent ? Date(timeIntervalSince1970: 2_000_000_000) : nil)
        }
    }

    private func sampleSource() throws -> HonbakoKit.Source {
        .init(key: "sample.render", name: "Sample Source", version: 1, contentRating: .safe,
              provider: HomeSampleRunner(books: try HonbakoSampleBooks.all()))
    }

    @Test("The shelf renders under its chips, washed with the last-read cover", arguments: [
        ("library-light", 1, false), ("library-dark", 1, true),
        ("gradient-red-cover-dark", 0, true), ("gradient-green-cover-dark", 2, true),
        ("gradient-red-cover-light", 0, false), ("gradient-green-cover-light", 2, false)
    ])
    func library(name: String, recent: Int, dark: Bool) async throws {
        let books = try library(recent: recent)
        let source = try sampleSource()
        await HonbakoCoverArtworkLoader.shared.prepare(books)
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] },
            snapshotLoader: { HonbakoLibrarySnapshot(saved: books, recent: []) })
        let search = HonbakoSearchPresentation()
        let view = HonbakoMainView(store: store, opening: HonbakoGridOpeningState(), search: search,
            insertion: HonbakoLibraryInsertionState(), openBook: { _, _ in })
        let image = try await render(view, size: Self.phone, dark: dark, name: name, until: Self.hasWash)
        let top = try #require(image.honbakoPixel(x: 0.5, y: 0.01)), bottom = try #require(image.honbakoPixel(x: 0.5, y: 0.985))
        let plain: (Double, Double, Double) = dark ? (0, 0, 0) : (1, 1, 1)
        if #available(iOS 26.0, *) {
            #expect(abs(bottom.0 - plain.0) + abs(bottom.1 - plain.1) + abs(bottom.2 - plain.2) < 0.06)
        }
        #expect(Self.hasWash(image), "The wash has the cover's colour")
        let text: (Double, Double, Double) = dark ? (1, 1, 1) : (0, 0, 0)
        #expect(HonbakoCoverTint.contrast(top, text) >= 11.5)
    }

    @Test("An empty shelf offers a source first, and Search once there is one", arguments: [
        ("empty-phone-dark", CGSize(width: 402, height: 874), true, false),
        ("empty-phone-light", CGSize(width: 402, height: 874), false, false),
        ("empty-duo-inner-dark", CGSize(width: 951, height: 669), true, false),
        ("empty-with-source-phone-dark", CGSize(width: 402, height: 874), true, true)
    ])
    func empty(name: String, size: CGSize, dark: Bool, hasSource: Bool) async throws {
        let source = try sampleSource()
        let store = HonbakoLibraryStore(searchSourceLoader: { hasSource ? [source] : [] },
            snapshotLoader: { HonbakoLibrarySnapshot(saved: [], recent: []) })
        let view = HonbakoMainView(store: store, opening: HonbakoGridOpeningState(), search: HonbakoSearchPresentation(),
            insertion: HonbakoLibraryInsertionState(), openBook: { _, _ in })
        _ = try await render(view, size: size, dark: dark, name: name)
        #expect(store.library.isEmpty)
    }

    @Test("Tag chips sit between Library and the sources, and a chosen tag narrows the shelf", arguments: [
        ("tags-phone-light", CGSize(width: 402, height: 874), false, ""),
        ("tags-phone-dark", CGSize(width: 402, height: 874), true, ""),
        ("tags-chosen-phone-dark", CGSize(width: 402, height: 874), true, "Favourites"),
        ("tags-chosen-duo-outer-light", CGSize(width: 375, height: 667), false, "Favourites"),
        ("tags-chosen-duo-inner-dark", CGSize(width: 951, height: 669), true, "A very long tag name that should not stretch its chip")
    ])
    func tags(name: String, size: CGSize, dark: Bool, chosen: String) async throws {
        let tags = ["Favourites", "To Read", "A very long tag name that should not stretch its chip"]
        let books = try HonbakoSampleBooks.all().enumerated().map { index, manga in
            HonbakoBook(manga: manga, isInLibrary: true, userTags: index == 1 ? [tags[1]] : [tags[0], tags[2]])
        }
        let source = try sampleSource()
        await HonbakoCoverArtworkLoader.shared.prepare(books)
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] },
            snapshotLoader: { HonbakoLibrarySnapshot(saved: books, recent: [], userTags: tags) })
        let previous = UserDefaults.standard.string(forKey: HonbakoLibraryTagFilter.storageKey)
        UserDefaults.standard.set(chosen, forKey: HonbakoLibraryTagFilter.storageKey)
        defer { UserDefaults.standard.set(previous, forKey: HonbakoLibraryTagFilter.storageKey) }
        let view = HonbakoMainView(store: store, opening: HonbakoGridOpeningState(), search: HonbakoSearchPresentation(),
            insertion: HonbakoLibraryInsertionState(), openBook: { _, _ in })
        _ = try await render(view, size: size, dark: dark, name: name)
        #expect(store.userTags == tags)
    }

    @Test("A source renders all its titles in one grid under the chips", arguments: [
        ("source-all-dark", CGSize(width: 402, height: 874), true),
        ("source-all-light", CGSize(width: 402, height: 874), false),
        ("source-all-wide-dark", CGSize(width: 951, height: 669), true)
    ])
    func source(name: String, size: CGSize, dark: Bool) async throws {
        let source = try sampleSource()
        let model = HonbakoSourceBrowseModel(source: source)
        await model.load()
        await model.describing?.value
        #expect(model.phase == .loaded)
        #expect(model.listings.map(\.id) == ["popular", "latest"], "Listings wait in the sheet")
        #expect(model.books.count == HonbakoSampleBooks.titles.count)
        let chips = HonbakoHomeChip.chips(for: [HonbakoHomeSource(source)])
        let view = SourceScene(model: model, chips: chips)
        _ = try await render(view, size: size, dark: dark, name: name)
    }

    private struct SourceScene: View {
        @ObservedObject var model: HonbakoSourceBrowseModel
        let chips: [HonbakoHomeChip]
        @State private var tint: HonbakoCoverTint?
        @StateObject private var opening = HonbakoGridOpeningState()

        var body: some View {
            NavigationStack {
                HonbakoSourceBrowseView(model: model, opening: opening, insertion: HonbakoLibraryInsertionState(),
                    tint: $tint, showsOptions: .constant(false), openBook: { _, _ in }, importBooks: { _ in })
                    .honbakoSafeAreaBar(edge: .top) {
                        HonbakoHomeChipsBar(chips: chips, selectionID: chips.first { $0.sourceKey != nil }?.id ?? "", select: { _ in })
                    }
                    .background { HonbakoTintedBackground(tint: tint) }
                    .navigationTitle(Text(verbatim: chips.first { $0.sourceKey != nil }?.title ?? ""))
                    .toolbarTitleDisplayMode(.inlineLarge)
            }
            .tint(HonbakoPalette.accent)
        }
    }

    @Test("The iPad sidebar holds many sources, long names and large text", arguments: [
        ("sidebar-many-light", false, DynamicTypeSize.large), ("sidebar-many-dark", true, .large),
        ("sidebar-many-large-text", false, .accessibility3)
    ])
    func sidebar(name: String, dark: Bool, text: DynamicTypeSize) async throws {
        let site = HonbakoHomeSite(id: "site.sample", name: "Sample Site With a Long Name",
                                   languages: [.init(key: "en", name: "English"), .init(key: "pt", name: "Português (Brasil)")], key: "pt")
        let short = HonbakoHomeSite(id: "site.short", name: "Sample Site", languages: [.init(key: "s.en", name: "English"), .init(key: "s.fr", name: "Français")], key: "s.en")
        let sources = (1...30).map { HonbakoHomeChip.source(key: "sample.\($0)", name: $0 == 2 ? "A Very Long Source Name That Cannot Fit" : "Source \($0)") }
        let chips = [.library, .tag("Favourites"), .tag("A tag with a rather long name too"), .site(site), .site(short)] + sources
        let view = HonbakoHomeSidebar(chips: chips, selection: .chip(site.id), notifications: 12, select: { _ in }, chooseLanguage: { _ in }, hide: {})
            .dynamicTypeSize(text)
            .background(Color(uiColor: .systemBackground))
        _ = try await render(view, size: CGSize(width: HonbakoPadSidebarWidth, height: 1000), dark: dark, name: name)
    }

    @Test("A site in several languages shows its name in the iPad sidebar")
    func sidebarSiteName() async throws {
        func print(named name: String) async throws -> UIImage {
            let site = HonbakoHomeSite(id: "site.sample", name: name, languages: [.init(key: "en", name: "English"), .init(key: "fr", name: "Français")], key: "en")
            let view = HonbakoHomeSidebar(chips: [.library, .site(site)], selection: .chip(HonbakoHomeChip.libraryID), notifications: 0,
                                          select: { _ in }, chooseLanguage: { _ in }, hide: {})
                .background(Color(uiColor: .systemBackground))
            return try await render(view, size: CGSize(width: HonbakoPadSidebarWidth, height: 500), dark: false, name: "sidebar-site-\(name)")
        }
        let wide = try await print(named: "MMMMMM"), narrow = try await print(named: "llllll")
        #expect(wide.pngData() != narrow.pngData(), "Two names must not look the same")
    }

    private func render<Content: View>(_ content: Content, size: CGSize, dark: Bool, name: String,
                                       until isReady: (UIImage) -> Bool = { _ in true }) async throws -> UIImage {
        let host = UIHostingController(rootView: content)
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<50 {
            window.layoutIfNeeded(); host.view.setNeedsLayout(); host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        func draw() -> UIImage {
            UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
        }
        var image = draw()
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while !isReady(image), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
            image = draw()
        }
        #expect(image.size == size)
        if let directory = ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"], !directory.isEmpty {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
        return image
    }
}

private extension UIImage {
    func honbakoPixel(x: Double, y: Double) -> (Double, Double, Double)? {
        guard let cgImage else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let px = CGFloat(x) * CGFloat(cgImage.width), py = CGFloat(1 - y) * CGFloat(cgImage.height)
        context.draw(cgImage, in: CGRect(x: -px, y: -py, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
        return (Double(bytes[0]) / 255, Double(bytes[1]) / 255, Double(bytes[2]) / 255)
    }
}
