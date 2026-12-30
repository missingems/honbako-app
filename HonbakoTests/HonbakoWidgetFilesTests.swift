@testable import Honbako
import Foundation
import HonbakoKit
import Testing
import UIKit

struct HonbakoWidgetFilesTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("widget-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func book(_ key: String, volume: String? = nil) -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: key, title: key, cover: "https://example.com/\(key).jpg"),
                    volumeCount: volume == nil ? 0 : 3, lastReadChapter: volume.map { .init(key: $0) })
    }

    private func snapshot(resume: String, page: Int = 1) -> HonbakoWidgetSnapshot {
        .init(generatedAt: .now, resume: .init(sourceID: FilesSource.key, mangaID: resume, title: resume, page: page),
              updates: [], readingDays: [])
    }

    private var picture: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 100, height: 150)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 150))
        }
    }

    @Test("A cover is drawn once at the widgets' size, named by the book, and cleared away when no widget shows it")
    func covers() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try #require(HonbakoWidgetFiles.Cover(book("one"))), second = try #require(HonbakoWidgetFiles.Cover(book("two")))
        #expect(HonbakoWidgetFiles.missing([first, second], in: directory) == [first.name, second.name])

        var written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [first], images: [first.name: picture],
                                                   replacing: nil, in: directory)
        #expect(written.snapshot.resume?.coverFile == first.name)
        #expect(written.changedKinds.contains(HonbakoWidgetSnapshot.resumeKind))
        #expect(HonbakoWidgetSnapshot.read(from: directory) == written.snapshot)
        #expect(HonbakoWidgetFiles.missing([first, second], in: directory) == [second.name])
        let file = try #require(HonbakoWidgetSnapshot.coverURL(file: first.name, directory: directory))
        #expect(UIImage(contentsOfFile: file.path)?.cgImage?.width == Int(HonbakoWidgetFiles.coverSize.width))

        written = try HonbakoWidgetFiles.write(snapshot(resume: "two"), covers: [second], images: [second.name: picture],
                                               replacing: written.snapshot, in: directory)
        #expect(written.snapshot.resume?.coverFile == second.name)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("A cover not in memory yet leaves the book the one it had")
    func keepsTheOldCover() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let series = try #require(HonbakoWidgetFiles.Cover(book("one", volume: "v1")))
        let next = try #require(HonbakoWidgetFiles.Cover(book("one", volume: "v2")))
        #expect(series.name != next.name, "A series wears the volume last read")
        let written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [series], images: [series.name: picture],
                                                   replacing: nil, in: directory)
        let later = try HonbakoWidgetFiles.write(snapshot(resume: "one", page: 2), covers: [next], images: [:],
                                                 replacing: written.snapshot, in: directory)
        #expect(later.snapshot.resume?.coverFile == series.name)
        #expect(later.snapshot.resume?.page == 2)
        #expect(later.changedKinds == [HonbakoWidgetSnapshot.resumeKind])
    }

    @Test("A book keeps the binding it had until its new one is drawn, and drawings nothing shows are cleared away")
    func bindings() throws {
        typealias Binding = HonbakoWidgetSnapshot.Binding
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        func draw(_ body: String) throws {
            for dark in [false, true] {
                let url = try #require(HonbakoWidgetSnapshot.bodyURL(file: Binding.file(body, dark: dark), directory: directory))
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1]).write(to: url)
            }
        }
        func isKept(_ body: String) -> Bool {
            HonbakoWidgetSnapshot.bodyURL(file: Binding.file(body, dark: true), directory: directory).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
        let id = HonbakoWidgetFiles.Cover.id(of: book("one"))
        let thin = Binding(spineOnRight: true, body: "paperback-40-right"), thick = Binding(spineOnRight: true, body: "paperback-400-right")
        let ordinary = try #require(Binding.ordinary.body)
        func write(_ binding: Binding, _ previous: HonbakoWidgetSnapshot?) throws -> HonbakoWidgetFiles.Written {
            try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [], images: [:], bindings: [id: binding], replacing: previous, in: directory)
        }
        var written = try write(thin, nil)
        #expect(written.snapshot.resume?.binding == Binding(spineOnRight: true), "Not drawn yet")
        try draw("paperback-40-right")
        try draw(ordinary)
        written = try write(thin, written.snapshot)
        #expect(written.snapshot.resume?.binding == thin)
        #expect(written.changedKinds == [HonbakoWidgetSnapshot.resumeKind])
        written = try write(thick, written.snapshot)
        #expect(written.snapshot.resume?.binding == thin)
        #expect(written.changedKinds.isEmpty)
        try draw("paperback-400-right")
        written = try write(thick, written.snapshot)
        #expect(written.snapshot.resume?.binding == thick)
        #expect(!isKept("paperback-40-right") && isKept("paperback-400-right") && isKept(ordinary))
    }

    @Test("A snapshot from before the books were bound still reads")
    func olderSnapshot() throws {
        let old = #"{"sourceID":"s","mangaID":"m","title":"T","updateCount":0}"#
        #expect(try JSONDecoder().decode(HonbakoWidgetSnapshot.Book.self, from: Data(old.utf8)).binding == nil)
    }

    @Test("A novel in the reader's own files is drawn as a hardback, a comic as a paperback, each once")
    @MainActor func draws() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let novel = HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: "novel", title: "novel"), formats: [.epub])
        let comic = HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: "comic", title: "comic"), formats: [.cbz])
        let maker = HonbakoWidgetBindings()
        var bound = await maker.bindings(of: [novel, comic], images: [:], in: directory, mayDraw: false)
        let hardback = try #require(bound[HonbakoWidgetFiles.Cover.id(of: novel)]), paperback = try #require(bound[HonbakoWidgetFiles.Cover.id(of: comic)])
        #expect(hardback.isHardback && !paperback.isHardback)
        func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("bindings").path)) ?? []).sorted() }
        #expect(files().isEmpty, "Nothing is drawn off the screen")
        bound = await maker.bindings(of: [novel, comic], images: [:], in: directory, mayDraw: true)
        let bodies = Set([hardback.body, paperback.body, HonbakoWidgetSnapshot.Binding.ordinary.body].compactMap { $0 })
        #expect(files() == bodies.flatMap { ["\($0)-dark.png", "\($0)-light.png"] }.sorted())
    }

    @Test("Writing the same content again changes nothing")
    func unchanged() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [], images: [:], replacing: nil, in: directory)
        let file = directory.appendingPathComponent(HonbakoWidgetSnapshot.fileName)
        let before = try Data(contentsOf: file)
        let again = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [], images: [:], replacing: nil, in: directory)
        #expect(again.changedKinds.isEmpty)
        #expect(!again.accessChanged)
        #expect(again.snapshot == written.snapshot)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("The series' cover stands in for a volume's under its own name, so the volume's still takes its place")
    func standIn() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let volume = try #require(HonbakoWidgetFiles.Cover(book("one", volume: "v1")))
        let series = try #require(HonbakoWidgetFiles.Cover(book("one")))
        #expect(volume.standIn == series.name && series.standIn == nil)
        var written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [volume], images: [series.name: picture],
                                                   replacing: nil, in: directory)
        #expect(written.snapshot.resume?.coverFile == series.name)
        #expect(HonbakoWidgetFiles.missing([volume], in: directory) == [volume.name])
        written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [volume], images: [volume.name: picture],
                                               replacing: written.snapshot, in: directory)
        #expect(written.snapshot.resume?.coverFile == volume.name)
        #expect(written.changedKinds == [HonbakoWidgetSnapshot.resumeKind])
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("covers").path) == [volume.name])
    }

    @Test("The shelf's covers are kept, also when nothing else names them, and only its own widget is told")
    func shelfCovers() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let covers = try ["one", "two"].map { try #require(HonbakoWidgetFiles.Cover(book($0))) }
        let images = Dictionary(uniqueKeysWithValues: covers.map { ($0.name, picture) })
        let start = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [covers[0]], images: images, replacing: nil, in: directory)
        var next = snapshot(resume: "one")
        next.shelf = ["one", "two"].map { .init(sourceID: FilesSource.key, mangaID: $0, title: $0) }
        let written = try HonbakoWidgetFiles.write(next, covers: covers, images: images, replacing: start.snapshot, in: directory)
        #expect(written.snapshot.shelf?.map(\.coverFile) == covers.map(\.name))
        #expect(written.changedKinds == [HonbakoWidgetSnapshot.shelfKind])
        #expect(HonbakoWidgetFiles.missing(covers, in: directory).isEmpty)
        let again = try HonbakoWidgetFiles.write(next, covers: covers, images: [:], replacing: written.snapshot, in: directory)
        #expect(again.changedKinds.isEmpty && again.snapshot == written.snapshot)
    }

    @Test("Only a book that stays on a widget and changes its cover counts as another cover")
    func changedCovers() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        func updates(_ keys: String...) -> HonbakoWidgetSnapshot {
            var snapshot = snapshot(resume: "none")
            snapshot.proExpiresAt = .distantFuture
            snapshot.updates = keys.map { .init(sourceID: FilesSource.key, mangaID: $0, title: $0) }
            return snapshot
        }
        let one = try #require(HonbakoWidgetFiles.Cover(book("one", volume: "v1"))), next = try #require(HonbakoWidgetFiles.Cover(book("one", volume: "v2")))
        let two = try #require(HonbakoWidgetFiles.Cover(book("two")))
        let images = [one.name: picture, two.name: picture, next.name: picture]
        var written = try HonbakoWidgetFiles.write(updates("one"), covers: [one], images: images, replacing: nil, in: directory)
        #expect(!written.coversChanged)
        written = try HonbakoWidgetFiles.write(updates("two", "one"), covers: [one, two], images: images, replacing: written.snapshot, in: directory)
        #expect(!written.coversChanged && written.changedKinds.contains(HonbakoWidgetSnapshot.updatesKind))
        written = try HonbakoWidgetFiles.write(updates("two", "one"), covers: [next, two], images: images, replacing: written.snapshot, in: directory)
        #expect(written.coversChanged)
    }
}

@MainActor
struct HonbakoWidgetCoversTests {
    private final class Shelf {
        var covers: Set<String>
        private(set) var asked: [String] = []
        init(_ covers: Set<String>) { self.covers = covers }

        func load(_ name: String) -> UIImage? {
            asked.append(name)
            return covers.contains(name) ? UIImage() : nil
        }
    }

    private func covers(_ shelf: Shelf) -> HonbakoWidgetCovers {
        .init(volumeCover: { shelf.load($0.coverVolume?.key ?? "?") }, seriesCover: { shelf.load($0.coverVolume == nil ? $0.id.mangaKey : "?") })
    }

    private func book(_ key: String, volume: String? = nil) -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: key, title: key, cover: "https://example.com/\(key).jpg"),
                    volumeCount: volume == nil ? 0 : 3, lastReadChapter: volume.map { .init(key: $0) })
    }

    private func names(_ book: HonbakoBook) throws -> HonbakoWidgetFiles.Cover { try #require(HonbakoWidgetFiles.Cover(book)) }

    @Test("The cover of a volume just opened is there before its place is saved")
    func opened() async throws {
        let covers = covers(Shelf(["v1", "v2"]))
        var settled = 0
        covers.settled = { settled += 1 }
        covers.open(book("one", volume: "v1"))
        await covers.wait(atMost: .seconds(20))
        #expect(Set(covers.pictures.keys) == [try names(book("one", volume: "v1")).name])
        covers.wrote([], for: [try names(book("two"))])
        #expect(covers.pictures.count == 1)
        covers.open(book("one", volume: "v2"))
        await covers.wait(atMost: .seconds(20))
        let second = try names(book("one", volume: "v2"))
        #expect(Set(covers.pictures.keys) == [second.name])
        #expect(settled == 2)
        covers.wrote([second.name], for: [second])
        #expect(covers.pictures.isEmpty)
    }

    @Test("A volume's cover that doesn't come is stood in for, and asked for again only later")
    func missed() async throws {
        let shelf = Shelf(["one"]), covers = covers(shelf), book = book("one", volume: "v1")
        let cover = try names(book), standIn = try #require(cover.standIn)
        for _ in 1...3 {
            covers.fetch([book], missing: [cover.name])
            await covers.wait(atMost: .seconds(20))
        }
        #expect(shelf.asked == ["v1", "one"])
        #expect(Set(covers.pictures.keys) == [standIn])
        covers.wrote([standIn], for: [cover])
        shelf.covers.insert("v1")
        covers.tryAgain()
        covers.fetch([book], missing: [cover.name])
        await covers.wait(atMost: .seconds(20))
        #expect(shelf.asked == ["v1", "one", "v1"])
        #expect(Set(covers.pictures.keys) == [cover.name])
    }

    @Test("Nobody waits long for a slow cover, and it still comes", .timeLimit(.minutes(1)))
    func slow() async throws {
        let gate = HonbakoCoverBatchCompletion()
        let covers = HonbakoWidgetCovers(volumeCover: { _ in await gate.wait(); return UIImage() }, seriesCover: { _ in nil })
        let book = book("one", volume: "v1")
        covers.open(book)
        await covers.wait(atMost: .milliseconds(20))
        #expect(covers.pictures.isEmpty)
        gate.finish()
        await covers.wait(atMost: .seconds(20))
        #expect(covers.pictures.count == 1)
    }
}
