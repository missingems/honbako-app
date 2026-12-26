@testable import Honbako
import AsyncDisplayKit
import Foundation
import HonbakoKit
import Testing
import UIKit
import ZIPFoundation

@MainActor
@Suite(.serialized)
struct HonbakoDownloadedChapterReadTests {
    @Test("A downloaded chapter opens with all its pages, from a folder or a compressed archive", arguments: [false, true])
    func readerShowsEveryDownloadedPage(compressed: Bool) async throws {
        let manga = HonbakoKit.Manga(sourceKey: "read-test-\(UUID().uuidString)", key: "/series/01EXAMPLE00000000000000001/Quiet-Harbor",
                                     title: "Quiet Harbor")
        let chapter = HonbakoKit.Chapter(key: "/chapters/01J76XZ795MDE8VJHSCCW8QK1R", title: "Chapter 185")
        let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
        let shelf = OfflineShelf.device
        defer { shelf.place(ofSource: manga.sourceKey).erase() }
        let folder = shelf.place(of: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for number in 1...18 {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
                UIColor(white: CGFloat(number) / 20, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
            }
            try image.jpegData(compressionQuality: 0.9)!.write(to: folder.appendingPathComponent(String(format: "%03d.jpg", number)))
        }
        ComicInfo(manga, chapter).write(to: folder)
        if compressed {
            try FileManager.default.zipItem(at: folder, to: shelf.archive(of: id), shouldKeepParent: false)
            try FileManager.default.removeItem(at: folder)
        }
        #expect(shelf.has(id))

        let listed = await shelf.read(id)
        print("READTEST compressed=\(compressed) listed=\(listed.count)")
        let model = ChapterPages(source: nil, manga: manga)
        _ = await model.open(chapter)
        print("READTEST compressed=\(compressed) reader=\(model.pages.count)")
        #expect(listed.count == 18)
        #expect(model.pages.count == 18)
    }

    private static func saveChapter(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter, compressed: Bool) throws -> ChapterIdentifier {
        let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
        let shelf = OfflineShelf.device
        let folder = shelf.place(of: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for number in 1...18 {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 1200)).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 800, height: 1200))
                UIColor(white: CGFloat(number) / 20, alpha: 1).setFill()
                context.fill(CGRect(x: 60, y: 60 + number * 40, width: 680, height: 300))
            }
            try image.jpegData(compressionQuality: 0.8)!.write(to: folder.appendingPathComponent(String(format: "%03d.jpg", number)))
        }
        ComicInfo(manga, chapter).write(to: folder)
        if compressed {
            try FileManager.default.zipItem(at: folder, to: shelf.archive(of: id), shouldKeepParent: false)
            try FileManager.default.removeItem(at: folder)
        }
        return id
    }

    @Test("The whole reader screen opens a downloaded chapter with all its pages")
    func readerShellOpensDownloadedChapter() async throws {
        let manga = HonbakoKit.Manga(sourceKey: "shell-\(UUID().uuidString)", key: "/series/01EXAMPLE00000000000000001/Quiet-Harbor",
                                     title: "Quiet Harbor")
        let chapter = HonbakoKit.Chapter(key: "/chapters/01J76XZ795MDE8VJHSCCW8QK1R", chapterNumber: 185, title: "Chapter 185")
        _ = try Self.saveChapter(manga: manga, chapter: chapter, compressed: true)
        defer { OfflineShelf.device.place(ofSource: manga.sourceKey).erase() }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: nil)
        reader.honbakoIsPreparingOpening = true
        window.rootViewController = reader
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let opened = await reader.honbakoWaitForOpening()
        reader.honbakoDidOpenPreparedBook()
        for _ in 0..<20 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        let label = (Mirror(reflecting: reader.controls.scrubber).children.first { $0.label == "pageLabel" }?.value as? UILabel)?.text
        print("READUI shell opened=\(opened) kind=\(type(of: reader.reader as Any)) total=\(reader.totalPages) label=\(label ?? "nil")")
        #expect(reader.totalPages == 18)
    }

    @Test("The scroll reader shows every page of a downloaded chapter", arguments: [false, true])
    func scrollReaderShowsDownloadedChapter(compressed: Bool) async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.pageList.givesPages = nil
        let manga = rig.reader.pageList.manga
        let chapter = HonbakoKit.Chapter(key: "/chapters/scroll-\(UUID().uuidString)", title: "Chapter 185")
        _ = try Self.saveChapter(manga: manga, chapter: chapter, compressed: compressed)
        defer { OfflineShelf.device.place(ofSource: manga.sourceKey).erase() }
        rig.reader.open(chapter, at: 1)
        try await rig.waitUntilOpen()
        try await WebtoonFixture.settle()
        let reported = rig.holding.lists.last?.count ?? 0
        let rows = rig.reader.collectionNode.numberOfSections > 0 ? rig.reader.collectionNode.numberOfItems(inSection: 0) : 0
        print("READUI scroll compressed=\(compressed) reported=\(reported) rows=\(rows) lists=\(rig.holding.lists.map(\.count))")
        #expect(reported == 18)
    }

    @Test("The book reader shows every page of a downloaded chapter",
          arguments: [(false, false), (true, false), (false, true), (true, true)])
    func bookReaderShowsDownloadedChapter(compressed: Bool, landscape: Bool) async throws {
        let rig = PagedRig(size: landscape ? PagedFixture.landscape : PagedFixture.portrait, count: 18)
        defer { rig.close() }
        rig.reader.pageList.givesPages = nil
        let manga = rig.reader.pageList.manga
        let chapter = HonbakoKit.Chapter(key: "/chapters/book-\(UUID().uuidString)", title: "Chapter 185")
        _ = try Self.saveChapter(manga: manga, chapter: chapter, compressed: compressed)
        defer { OfflineShelf.device.place(ofSource: manga.sourceKey).erase() }
        try await rig.open(chapter, startPage: 1)
        try await rig.settle()
        let reported = rig.holding.lists.last?.count ?? 0
        print("READUI book compressed=\(compressed) landscape=\(landscape) reported=\(reported) "
            + "counter=\(rig.reader.honbakoScrubberPageCount) spreads=\(rig.reader.honbakoScrubberSpreads)")
        #expect(reported == 18)
        #expect(rig.reader.honbakoScrubberPageCount == 18)
    }
}
