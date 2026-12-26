@testable import Honbako
import HonbakoKit
import Foundation
import Testing
import UIKit

@MainActor
struct HonbakoBookFormatTests {
    @Test("A local series takes its kinds from its files, whatever the case of the extension")
    func localFormats() {
        let formats = HonbakoBookFormat.formats(sourceKey: FilesSource.key,
            fileNames: ["Local/Dragons/v01.CBZ", "Local/Dragons/v02.epub", "Local/Dragons/extra.zip", "Local/Dragons/notes.txt"])
        #expect(formats == [.cbz, .epub, .zip])
        #expect(HonbakoBookFormat.formats(sourceKey: FilesSource.key, fileNames: []).isEmpty)
    }

    @Test("Servers and online sources are their own kinds")
    func sourceKinds() {
        #expect(HonbakoBookFormat.formats(sourceKey: "komga.home", fileNames: []) == [.server])
        #expect(HonbakoBookFormat.formats(sourceKey: "kavita.home", fileNames: []) == [.server])
        #expect(HonbakoBookFormat.formats(sourceKey: "suwayomi.home", fileNames: []) == [.online])
    }

    @Test("The menu offers only kinds the library holds, in a fixed order")
    func availableKinds() {
        let books = [book("a", [.online]), book("b", [.cbz, .epub]), book("c", [])]
        #expect(HonbakoBookFormat.available(in: books) == [.epub, .cbz, .online])
    }

    @Test("A filter keeps books with that kind, and no filter keeps every book")
    func filtering() {
        let books = [book("a", [.online]), book("b", [.cbz, .epub]), book("c", [])]
        #expect(books.filtered(by: .epub).map(\.manga.key) == ["b"])
        #expect(books.filtered(by: .server).isEmpty)
        #expect(books.filtered(by: nil).count == 3)
    }

    @Test("The shelf's ordering keeps each book's kinds, so the filter still matches")
    func gridOrderKeepsFormats() {
        var order = HonbakoGridOrder(defaults: nil)
        let shelf = order.books(catalog: [], library: [book("b", [.epub])])
        #expect(shelf.first?.formats == [.epub])
    }

    @Test("A shelf book says whether it is still coming out and how much there is; a novel in one file names its author")
    func shelfDetail() {
        func detail(_ status: HonbakoKit.PublishingStatus, _ formats: Set<HonbakoBookFormat>, count: Int, sourceKey: String = "online",
                    finished: Date? = nil) -> HonbakoBook {
            let manga = HonbakoKit.Manga(sourceKey: sourceKey, key: "k", title: "T", authors: ["H. G. Wells"], status: status)
            return HonbakoBook(manga: manga, chapterLabel: "Ch. 1", finishedReadingAt: finished, volumeCount: count, formats: formats)
        }
        #expect(detail(.ongoing, [.online], count: 245).shelfDetail == "Ongoing · 245 ch.")
        #expect(detail(.completed, [.online], count: 1).shelfDetail == "Ended · 1 chapter")
        #expect(detail(.unknown, [.online], count: 12).shelfDetail == "12 chapters")
        #expect(detail(.completed, [.online], count: 90, finished: .now).shelfDetail == "Finished · 90 ch.")
        #expect(detail(.completed, [.online], count: 90).publicationSummary == "Ended · 90 ch.")
        #expect(detail(.unknown, [.cbz], count: 5, sourceKey: FilesSource.key).shelfDetail == "5 volumes")
        #expect(detail(.unknown, [.epub], count: 1, sourceKey: FilesSource.key).shelfDetail == "H. G. Wells")
        #expect(detail(.unknown, [.online], count: 0).shelfDetail == "H. G. Wells", "A source that says nothing leaves the author")
        #expect(detail(.unknown, [.online], count: 0).publicationSummary == nil)
    }

    @Test("A book found in a source counts one translation's chapters, each number once")
    func foundChapters() {
        func chapter(_ key: String, _ number: Float?, _ language: String) -> HonbakoKit.Chapter { .init(key: key, chapterNumber: number, language: language) }
        let manga = HonbakoKit.Manga(sourceKey: "online", key: "k", title: "T", chapters: [
            chapter("a", 1, "en"), chapter("b", 1, "en"), chapter("c", 2, "en"), chapter("d", nil, "en"),
            chapter("e", 1, "fr"), chapter("f", 2, "fr")], status: .ongoing)
        #expect(HonbakoBook(manga: manga).shelfDetail == "Ongoing · 3 ch.")
    }

    private func book(_ key: String, _ formats: Set<HonbakoBookFormat>) -> HonbakoBook {
        HonbakoBook(manga: HonbakoKit.Manga(sourceKey: FilesSource.key, key: key, title: key), formats: formats)
    }
}

@MainActor
struct HonbakoVolumeStackTests {
    @Test("The volume being read tops the stack, with the next ones under it")
    func currentOnTop() async {
        let model = await loaded(count: 8, current: 3)
        #expect(model.stack(limit: 5).map(\.chapter.key) == ["v3", "v4", "v5", "v6", "v7"])
    }

    @Test("Near the end of a series, earlier volumes fill the stack")
    func wrapsToEarlierVolumes() async {
        let model = await loaded(count: 6, current: 5)
        #expect(model.stack(limit: 5).map(\.chapter.key) == ["v5", "v6", "v4", "v3", "v2"])
    }

    @Test("With nothing started, the first volume tops the stack; a short series stacks what it has")
    func freshSeries() async {
        let model = await loaded(count: 2, current: nil)
        #expect(model.stack(limit: 5).map(\.chapter.key) == ["v1", "v2"])
    }

    @Test("The opening animation and the grid share one first load")
    func preparesOnce() async {
        let provider = StackProvider(count: 3, current: nil)
        let model = HonbakoVolumeShelfModel(book: HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "local", key: "s", title: "S")),
                                            provider: provider)
        async let first: Void = model.prepare()
        async let second: Void = model.prepare()
        _ = await (first, second)
        #expect(provider.loads == 1)
        #expect(model.volumes.count == 3)
    }

    private func loaded(count: Int, current: Int?) async -> HonbakoVolumeShelfModel {
        let model = HonbakoVolumeShelfModel(book: HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "local", key: "s", title: "S")),
                                            provider: StackProvider(count: count, current: current))
        await model.prepare()
        return model
    }
}

@MainActor
private final class StackProvider: HonbakoVolumeProviding {
    let count: Int
    let current: Int?
    private(set) var loads = 0

    init(count: Int, current: Int?) {
        self.count = count
        self.current = current
    }

    func volumes(for book: HonbakoBook) async -> [HonbakoChapterSnapshot] {
        loads += 1
        return (1...count).reversed().map { number in
            HonbakoChapterSnapshot(id: ChapterIdentifier(sourceKey: "local", mangaKey: "s", chapterKey: "v\(number)"),
                chapter: HonbakoKit.Chapter(key: "v\(number)", volumeNumber: Float(number), chapterNumber: nil, title: nil),
                completed: current.map { number < $0 } ?? false, currentPage: nil, totalPages: nil,
                isCurrent: number == current, canRead: true)
        }
    }

    func artwork(for volume: HonbakoChapterSnapshot, book: HonbakoBook) async -> HonbakoVolumeArtwork? { nil }
    func seriesCover(for book: HonbakoBook) async -> UIImage? { nil }
    func setRead(_ read: Bool, volumes: [HonbakoChapterSnapshot], book: HonbakoBook) async {}
    func canDelete(book: HonbakoBook) -> Bool { false }
    func delete(_ volumes: [HonbakoChapterSnapshot], book: HonbakoBook) async {}
}
