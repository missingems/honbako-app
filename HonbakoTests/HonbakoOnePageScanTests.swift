@testable import Honbako
import Foundation
import HonbakoKit
import Testing
import ZIPFoundation

@Suite struct HonbakoOnePageScanTests {
    @Test("A one-page list that is a maintenance picture is recognised; a real page is not")
    func maintenancePageList() {
        let notice = HonbakoKit.Page(.at(URL(string: "https://notices.example/maintainance.jpg")!))
        let page = HonbakoKit.Page(.at(URL(string: "https://pages.example/manga/A-Story/0001-001.png")!))
        #expect(OnePageScan.isClosedNotice([notice]))
        #expect(!OnePageScan.isClosedNotice([page]))
        #expect(!OnePageScan.isClosedNotice([page, notice]))
    }

    @Test("Chapters saved as the same single picture are found, in folders and archives; real chapters are left alone")
    func findsRepeatedSinglePages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("placeholder-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let manga = HonbakoKit.Manga(sourceKey: "en.example", key: "story", title: "A Story")
        let series = root.appendingPathComponent(manga.sourceKey).appendingPathComponent(manga.key)
        let notice = Data("the same maintenance picture".utf8)

        func chapter(_ key: String, pages: [Data]) throws -> URL {
            let folder = series.appendingPathComponent(key)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (index, data) in pages.enumerated() {
                try data.write(to: folder.appendingPathComponent(String(format: "%03d.jpg", index + 1)))
            }
            ComicInfo(manga, .init(key: key)).write(to: folder)
            return folder
        }
        _ = try chapter("c1", pages: [notice])
        _ = try chapter("c2", pages: [notice])
        _ = try chapter("c3", pages: [Data("a real one-page chapter".utf8)])
        _ = try chapter("c4", pages: [notice, Data("page two".utf8)])
        let archived = try chapter("c5", pages: [notice])
        try FileManager.default.zipItem(at: archived, to: archived.appendingPathExtension("cbz"), shouldKeepParent: false)
        try FileManager.default.removeItem(at: archived)

        let found = OnePageScan.placeholderChapters(in: root)
        #expect(Set(found.map(\.identifier.chapterKey)) == ["c1", "c2", "c5"])
        #expect(found.allSatisfy { $0.manga.sourceKey == "en.example" && $0.manga.key == "story" })
        #expect(found.allSatisfy { $0.chapter.key == $0.identifier.chapterKey })
        let onePage = OnePageScan.onePageChapters(in: root)
        #expect(Set(onePage.map(\.chapter.identifier.chapterKey)) == ["c1", "c2", "c3", "c5"],
                "Every one-page chapter is found, whether or not another shares its picture")
    }

    @MainActor
    @Test("Only series with a finished chapter are looked through, and their folders name them")
    func seriesWithDownloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("series-folders-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func make(_ series: MangaIdentifier, _ entries: [String]) throws {
            let folder = root.appendingPathComponent(OnePageScan.folder(of: series))
            for entry in entries {
                try FileManager.default.createDirectory(at: folder.appendingPathComponent(entry), withIntermediateDirectories: true)
            }
        }
        let saved = MangaIdentifier(sourceKey: "java:en.site", mangaKey: "/series/jjk")
        let unfinished = MangaIdentifier(sourceKey: "java:en.site", mangaKey: "/series/other")
        let empty = MangaIdentifier(sourceKey: "web", mangaKey: "empty")
        #expect(OnePageScan.seriesFolders(in: root).isEmpty)
        try make(saved, ["c1"])
        try make(unfinished, [OfflineShelf.unfinishedMark + "c1"])
        try make(empty, [""])
        #expect(OnePageScan.seriesFolders(in: root) == [OnePageScan.folder(of: saved)])
        #expect(OfflineShelf(root: root).place(of: saved).path.hasSuffix(OnePageScan.folder(of: saved)), "The place downloads are saved to")
    }
}

@MainActor @Suite struct HonbakoMissingPagesTests {
    private actor PagesRunner: HonbakoKit.SourceProvider {
        let count: Int
        init(count: Int) { self.count = count }
        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
            .init(entries: [], hasNextPage: false)
        }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
            (1...count).map { HonbakoKit.Page(.at(URL(string: "https://example.com/\($0).png")!)) }
        }
    }

    @Test("One-page downloads of a series are found by their keys, without their saved metadata; full ones and others are left")
    func findsOnePageChaptersByKey() async throws {
        let manga = HonbakoKit.Manga(sourceKey: "missing-pages-\(UUID().uuidString)", key: "/series/jjk", title: "A Story")
        let shelf = OfflineShelf(root: FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)"))
        defer { shelf.root.erase() }
        let check = MissingPages(keeper: OfflineKeeper(shelf: shelf, tell: { _ in }))
        func save(_ key: String, pages: Int, archive: Bool) throws {
            let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: key)
            let folder = shelf.place(of: id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for number in 1...pages {
                try Data("page \(number) of \(key)".utf8).write(to: folder.appendingPathComponent(String(format: "%03d.jpg", number)))
            }
            if archive {
                try FileManager.default.zipItem(at: folder, to: shelf.archive(of: id), shouldKeepParent: false)
                try FileManager.default.removeItem(at: folder)
            }
        }
        try save("/chapters/186", pages: 1, archive: true)
        try save("/chapters/187", pages: 1, archive: false)
        try save("/chapters/185", pages: 18, archive: true)
        let chapters = ["/chapters/188", "/chapters/187", "/chapters/186", "/chapters/185"].map { HonbakoKit.Chapter(key: $0) }

        let full = HonbakoKit.Source(key: manga.sourceKey, name: "Eighteen", version: 1, languages: ["en"],
                                     contentRating: .safe, provider: PagesRunner(count: 18))
        let found = await check.look(at: chapters, of: manga, from: full)
        #expect(found.missing.map(\.key) == ["/chapters/187", "/chapters/186"])
        #expect(found.unasked == 0)

        let single = HonbakoKit.Source(key: manga.sourceKey, name: "One", version: 1, languages: ["en"],
                                       contentRating: .safe, provider: PagesRunner(count: 1))
        let genuine = await check.look(at: chapters, of: manga, from: single)
        #expect(genuine.missing.isEmpty, "A chapter the source also lists as one page is left alone")

        let offline = await check.look(at: chapters, of: manga, from: nil)
        #expect(offline.missing.isEmpty && offline.unasked == 2)
    }
}

@Suite struct HonbakoPageFileNameTests {
    @Test("Downloaded pages are named by their number, three digits at least")
    func names() {
        #expect(OfflinePage.name(1) == "001")
        #expect(OfflinePage.name(18) == "018")
        #expect(OfflinePage.name(250) == "250")
        #expect(OfflinePage.name(1204) == "1204")
    }
}
