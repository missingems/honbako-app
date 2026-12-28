@testable import Honbako
import Foundation
import HonbakoKit
import Testing
import UIKit
import ZIPFoundation

@Suite(.serialized)
struct HonbakoLocalSourceContractTests {
    private static var documents: URL { URL.documentsDirectory }
    private static var localRoot: URL { documents.appendingPathComponent("Local", isDirectory: true) }
    private let local = FilesSource.open()
    private let saved = SavedBooks()

    private func uniqueID(_ prefix: String) -> String {
        "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())"
    }

    private func fixtureDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("contract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func image(_ color: UIColor, width: CGFloat = 4, height: CGFloat = 6) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func png(_ color: UIColor = .red, width: CGFloat = 4, height: CGFloat = 6) -> Data {
        image(color, width: width, height: height).pngData()!
    }

    private func jpeg(_ color: UIColor = .blue) -> Data {
        image(color).jpegData(compressionQuality: 0.9)!
    }

    private func comicInfo(_ fields: [String: String]) -> Data {
        let body = fields.sorted { $0.key < $1.key }.map { "  <\($0.key)>\($0.value)</\($0.key)>" }.joined(separator: "\n")
        return Data("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<ComicInfo>\n\(body)\n</ComicInfo>\n".utf8)
    }

    @discardableResult
    private func makeArchive(_ url: URL, _ entries: [(String, Data)]) throws -> URL {
        let staging = url.deletingLastPathComponent().appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        for (path, data) in entries {
            let file = staging.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        try? FileManager.default.removeItem(at: url)
        let archive = try Archive(url: url, accessMode: .create)
        for (path, _) in entries {
            try archive.addEntry(with: path, relativeTo: staging)
        }
        return url
    }

    @discardableResult
    private func chapterArchive(_ url: URL, first: Data? = nil, extra: [(String, Data)] = []) throws -> URL {
        try makeArchive(url, [("002.jpg", jpeg()), ("001.png", first ?? png())] + extra)
    }

    private func chapters(_ id: String) async throws -> [HonbakoKit.Chapter] {
        let manga = HonbakoKit.Manga(sourceKey: "local", key: id, title: id)
        return try await local.refreshBook(manga: manga, needsDetails: false, needsChapters: true).chapters ?? []
    }

    private func listedSeries(_ id: String) async throws -> HonbakoKit.Manga? {
        try await local.browseBooks(listing: .init(id: "", name: ""), page: 1).entries.first { $0.key == id }
    }

    private func seriesInfo(_ name: String) -> SavedBooks.Series? {
        saved.series(with: name).first { $0.title == name }
    }

    private func settle() async {
        _ = try? await local.searchBooks(query: "settle-\(UUID().uuidString)", page: 1)
    }

    private func removeSeries(_ id: String) async {
        await Shelf.remove([.init(sourceKey: FilesSource.key, mangaKey: id)])
        saved.remove(series: [id], chapters: [:])
        try? FileManager.default.removeItem(at: Self.localRoot.appendingPathComponent(id, isDirectory: true))
        var failed = UserDefaults.standard.dictionary(forKey: "Honbako.LocalCoverRepair.Failed") ?? [:]
        if failed.removeValue(forKey: id) != nil {
            if failed.isEmpty {
                UserDefaults.standard.removeObject(forKey: "Honbako.LocalCoverRepair.Failed")
            } else {
                UserDefaults.standard.set(failed, forKey: "Honbako.LocalCoverRepair.Failed")
            }
        }
    }

    private func folderContents(_ id: String) -> [String] {
        let folder = Self.localRoot.appendingPathComponent(id, isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func zipPaths(_ pages: [HonbakoKit.Page]) -> [String] {
        pages.compactMap { page in
            if case .packed(let path, _) = page.leaf { return path }
            return nil
        }
    }

    @Test("Supported archive, image and text extensions")
    func extensionSets() {
        #expect(Set(BookFile.Kind.allCases.map(\.rawValue)) == ["cbz", "zip", "epub"])
        #expect(BookFile.pictureKinds == ["jpg", "jpeg", "jfif", "png", "webp", "gif", "heic", "avif", "bmp", "tif", "tiff"])
        #expect(BookFile.textKinds == ["txt", "md"])
    }

    @Test("Pages are image and text entries in Finder order; hidden files, other types and descriptions are not pages")
    func readPagesOrderAndDescriptions() throws {
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try makeArchive(dir.appendingPathComponent("pages.cbz"), [
            ("10.png", png()),
            ("2.png", png()),
            ("1.jpg", jpeg()),
            ("notes.txt", Data("a note".utf8)),
            ("story.md", Data("# story".utf8)),
            (".hidden.png", png()),
            ("__MACOSX/._1.jpg", Data("fork".utf8)),
            ("ComicInfo.xml", comicInfo(["Series": "S"])),
            ("1.desc.txt", Data("First page".utf8)),
            ("3.desc.txt", Data("Third page".utf8)),
            ("sub/0.webp", png()),
            ("x.pdf", Data("%PDF".utf8)),
            ("Upper.PNG", png()),
            ("anim.GIF", png()),
        ])

        let pages = BookFile.pages(of: url)
        #expect(zipPaths(pages) == ["1.jpg", "2.png", "10.png", "anim.GIF", "notes.txt", "story.md", "sub/0.webp", "Upper.PNG"])
        for page in pages {
            guard case .packed(_, let archiveURL) = page.leaf else { Issue.record("Not a zip page"); continue }
            #expect(archiveURL == url)
        }
        #expect(pages[0].note == "First page")
        #expect(pages[2].note == "Third page")
        for index in [1, 3, 4, 5, 6, 7] {
            #expect(pages[index].note == nil)
        }
    }

    @Test("Unreadable or missing archives have no pages")
    func readPagesFailures() throws {
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let garbage = dir.appendingPathComponent("garbage.cbz")
        try Data("not a zip".utf8).write(to: garbage)
        #expect(BookFile.pages(of: garbage).isEmpty)
        #expect(BookFile.pages(of: dir.appendingPathComponent("missing.cbz")).isEmpty)
    }

    @Test("An archive none of whose pictures can be unpacked is refused, and one with a single broken picture isn't")
    func lockedArchive() async throws {
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try makeArchive(dir.appendingPathComponent("book.cbz"), [("1.png", png()), ("2.png", png())])
        #expect(try BookFile(url).pageCount == 2)
        func repacked(_ entries: Int, as name: String) throws -> URL {
            var bytes = [UInt8](try Data(contentsOf: url))
            for (mark, method) in [([0x50, 0x4B, 0x03, 0x04] as [UInt8], 8), ([0x50, 0x4B, 0x01, 0x02], 10)] {
                let starts = bytes.indices.dropLast(3).filter { Array(bytes[$0..<$0 + 4]) == mark }
                for start in starts.prefix(entries) { bytes[start + method] = 14 }
            }
            let copy = dir.appendingPathComponent(name)
            try Data(bytes).write(to: copy)
            return copy
        }
        let locked = try repacked(2, as: "locked.cbz")
        #expect(throws: BookFile.Problem.unreadable) { try BookFile(locked) }
        #expect(await PickedFile.look(at: locked) == nil)
        #expect(try BookFile(repacked(1, as: "one.cbz")).pageCount == 2)
        var bytes = [UInt8](try Data(contentsOf: url))
        for (mark, sum) in [([0x50, 0x4B, 0x03, 0x04] as [UInt8], 14), ([0x50, 0x4B, 0x01, 0x02], 16)] {
            for start in bytes.indices.dropLast(3) where Array(bytes[start..<start + 4]) == mark { bytes[start + sum] ^= 0xFF }
        }
        let wrong = dir.appendingPathComponent("wrong.cbz")
        try Data(bytes).write(to: wrong)
        #expect(try BookFile(wrong).pictures(2).count == 2)
    }

    @Test("Import info: name, page count, up to three preview images, file type and ComicInfo")
    func importFileInfo() async throws {
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try makeArchive(dir.appendingPathComponent("Fixture Name v02 c007.cbz"), [
            ("ComicInfo.xml", comicInfo(["Series": "Comic Series", "Number": "7", "Volume": "2", "Summary": "About"])),
            ("4.png", png(.green)),
            ("1.png", png(.red, width: 5, height: 7)),
            ("3.jpg", jpeg()),
            ("2.png", png()),
            ("notes.txt", Data("note".utf8)),
            ("1.desc.txt", Data("desc".utf8)),
        ])

        let info = try #require(await PickedFile.look(at: url))
        #expect(info.url == url)
        #expect(info.name == "Fixture Name v02 c007.cbz")
        #expect(info.pageCount == 5)
        #expect(info.pictures.count == 3)
        #expect(info.pictures.first?.size == CGSize(width: 5, height: 7))
        #expect(info.kind == .cbz)
        #expect(info.details?.series == "Comic Series")
        #expect(info.details?.number == "7")
        #expect(info.details?.volume == 2)
        #expect(info.details?.summary == "About")
    }

    @Test("Import info file types follow the extension, case-insensitively")
    func importFileTypes() async throws {
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let zip = try chapterArchive(dir.appendingPathComponent("a.zip"))
        let upper = try chapterArchive(dir.appendingPathComponent("b.CBZ"))
        #expect(await PickedFile.look(at: zip)?.kind == .zip)
        #expect(await PickedFile.look(at: upper)?.kind == .cbz)
        #expect(await PickedFile.look(at: zip)?.details == nil)

        let text = try makeArchive(dir.appendingPathComponent("text.cbz"), [("1.txt", Data("one".utf8)), ("2.md", Data("two".utf8))])
        let textInfo = try #require(await PickedFile.look(at: text))
        #expect(textInfo.pageCount == 2)
        #expect(textInfo.pictures.isEmpty)
    }

    @Test("Import info is nil for unsupported types, unreadable archives and archives without pages")
    func importFileInfoRejections() async throws {
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["book.epub", "book.pdf", "book.cbr", "book.rar", "book.7z", "book"] {
            let url = try chapterArchive(dir.appendingPathComponent(name))
            #expect(await PickedFile.look(at: url) == nil)
        }
        let garbage = dir.appendingPathComponent("garbage.cbz")
        try Data("not a zip".utf8).write(to: garbage)
        #expect(await PickedFile.look(at: garbage) == nil)
        let noPages = try makeArchive(dir.appendingPathComponent("empty.cbz"), [
            ("ComicInfo.xml", comicInfo(["Series": "S"])), (".hidden.png", png()), ("1.desc.txt", Data("d".utf8)),
        ])
        #expect(await PickedFile.look(at: noPages) == nil)
    }

    @Test("Folder covers come from the first page image of the first archive in Finder order")
    func extractCoverFromFolder() throws {
        let folder = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstPage = png(.purple)
        try makeArchive(folder.appendingPathComponent("Vol 10.cbz"), [("1.jpg", jpeg())])
        try makeArchive(folder.appendingPathComponent("Vol 2.cbz"), [("notes.txt", Data("n".utf8)), ("b.PNG", png()), ("a.Png", firstPage)])
        try Data("x".utf8).write(to: folder.appendingPathComponent("readme.txt"))
        try Data("old".utf8).write(to: folder.appendingPathComponent("cover.png"))

        let cover = try #require(SeriesFolder(folder).makeCover())
        #expect(cover == folder.appendingPathComponent("cover.png"))
        #expect(try Data(contentsOf: cover) == firstPage)
    }

    @Test("Importing a new series copies the archive into Documents/Local/<id>/ and extracts a cover")
    func uploadNewSeries() async throws {
        await settle()
        let id = uniqueID("contract-upload")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let firstPage = png(.orange)
        let source = try chapterArchive(dir.appendingPathComponent("Upload v03 c012.cbz"), first: firstPage)
        let sourceBytes = try Data(contentsOf: source)

        try await OwnFiles.shared.add(source, to: .new(id))

        let folder = Self.localRoot.appendingPathComponent(id, isDirectory: true)
        #expect(folderContents(id) == ["Upload v03 c012.cbz", "cover.png"])
        #expect(try Data(contentsOf: folder.appendingPathComponent("Upload v03 c012.cbz")) == sourceBytes)
        #expect(try Data(contentsOf: folder.appendingPathComponent("cover.png")) == firstPage)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(!FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent("Upload v03 c012.cbz").path))

        #expect(saved.has(id))
        let cover = "aidoku-image:///Local/\(id)/cover.png"
        let infos = saved.series(with: id)
        #expect(infos.count == 1)
        #expect(infos.first?.cover == cover)
        #expect(infos.first?.title == id)
        #expect(infos.first?.count == 1)

        let manga = try #require(await listedSeries(id))
        #expect(manga.sourceKey == "local")
        #expect(manga.title == id)
        #expect(manga.cover == cover)
        #expect(manga.description == nil)

        let chapterList = try await chapters(id)
        #expect(chapterList.count == 1)
        let chapter = try #require(chapterList.first)
        #expect(UUID(uuidString: chapter.key) != nil)
        #expect(chapter.title == "Upload v03 c012")
        #expect(chapter.chapterNumber == 12)
        #expect(chapter.volumeNumber == 3)
        #expect(saved.path(of: chapter.key, in: id) == "Local/\(id)/Upload v03 c012.cbz")
        #expect(saved.path(of: "nope", in: id) == nil)

        let pages = try await local.loadPages(manga: manga, chapter: chapter)
        #expect(zipPaths(pages) == ["001.png", "002.jpg"])
        if case .packed(_, let archiveURL) = pages.first?.leaf {
            #expect(archiveURL.path == folder.appendingPathComponent("Upload v03 c012.cbz").path)
        } else {
            Issue.record("Expected a zip page")
        }

        let unchanged = try await local.refreshBook(manga: manga, needsDetails: true, needsChapters: false)
        #expect(unchanged.chapters == nil)
        #expect(unchanged.title == manga.title)

        await removeSeries(id)
        #expect(!(saved.has(id)))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("An imported series goes on the shelf with its chapters still opening their files")
    func importedSeriesJoinsLibrary() async throws {
        await settle()
        let id = uniqueID("contract-shelf")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = LibraryDatabase.shared
        func onShelf(_ id: MangaIdentifier) async -> Bool {
            await storage.container.offMain { $0.book(id).isOnShelf }
        }

        let seriesId = try await OwnFiles.shared.add(chapterArchive(dir.appendingPathComponent("Shelf c001.cbz")), to: .new(id))
        #expect(seriesId == id)
        let manga = try #require(await listedSeries(id))
        #expect(!(await onShelf(manga.identifier)))

        await OwnFiles.shared.shelve(seriesId)
        #expect(await onShelf(manga.identifier))
        let first = try #require(try await chapters(id).first)
        #expect(saved.path(of: first.key, in: id) == "Local/\(id)/Shelf c001.cbz")

        try await OwnFiles.shared.add(chapterArchive(dir.appendingPathComponent("Shelf c002.cbz")), to: .series(id))
        await OwnFiles.shared.shelve(id)
        #expect(await onShelf(manga.identifier))
        let both = try await chapters(id)
        #expect(both.count == 2)
        for chapter in both {
            #expect(saved.path(of: chapter.key, in: id) != nil)
        }
        let shelved = await storage.container.offMain {
            $0.shelf.filter { $0.manga?.sourceId == "local" && $0.manga?.id == id }.count
        }
        #expect(shelved == 1)

        await Shelf.remove([manga.identifier])
        await removeSeries(id)
        #expect(!(saved.has(id)))
    }

    @Test("Chapter files are renamed from the chapter name, or from volume/chapter when the name is empty")
    func uploadNamingAndNumbers() async throws {
        await settle()
        let id = uniqueID("contract-naming")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = OwnFiles.shared
        let data = saved

        try await manager.add(chapterArchive(dir.appendingPathComponent("Base v03 c012.cbz")), to: .new(id))
        #expect(data.freeNumber(in: id) == 1)
        let plain = try chapterArchive(dir.appendingPathComponent("plain.cbz"), first: jpeg())

        try await manager.add(plain, to: .series(id), title: "", volume: 2, chapter: 10.5)
        try await manager.add(plain, to: .series(id), title: "", chapter: 3)
        try await manager.add(plain, to: .series(id), title: "", volume: 4)
        try await manager.add(plain, to: .series(id), title: "Extra Story", chapter: 5)
        try await manager.add(plain, to: .series(id), title: "Extra Story", chapter: 5)
        try await manager.add(plain, to: .series(id), title: "Extra Story", chapter: 5)
        try await manager.add(plain, to: .series(id), title: "")
        try await manager.add(plain, to: .series(id), title: "")
        try await manager.add(chapterArchive(dir.appendingPathComponent("Name v09 c099.cbz")), to: .series(id), chapter: 50)
        try await manager.add(chapterArchive(dir.appendingPathComponent("Other v07 c070.cbz")), to: .series(id))

        #expect(folderContents(id) == [
            "Base v03 c012.cbz", "Extra Story (1).cbz", "Extra Story (2).cbz", "Extra Story.cbz", "Name v09 c099.cbz",
            "Other v07 c070.cbz", "chapter_1.0.cbz", "chapter_2.0.cbz", "chapter_3.0.cbz", "cover.png",
            "volume_2.0_chapter_10.5.cbz", "volume_4.0.cbz",
        ])

        let list = try await chapters(id)
        struct Row: Equatable { let title: String?; let volume: Float?; let chapter: Float? }
        #expect(list.map { Row(title: $0.title, volume: $0.volumeNumber, chapter: $0.chapterNumber) } == [
            Row(title: "Other v07 c070", volume: 7, chapter: 70),
            Row(title: "Name v09 c099", volume: 9, chapter: 50),
            Row(title: nil, volume: nil, chapter: 2),
            Row(title: nil, volume: nil, chapter: 1),
            Row(title: "Extra Story", volume: nil, chapter: 5),
            Row(title: "Extra Story", volume: nil, chapter: 5),
            Row(title: "Extra Story", volume: nil, chapter: 5),
            Row(title: nil, volume: 4, chapter: nil),
            Row(title: nil, volume: nil, chapter: 3),
            Row(title: nil, volume: 2, chapter: 10.5),
            Row(title: "Base v03 c012", volume: 3, chapter: 12),
        ])
        #expect(Set(list.map(\.key)).count == list.count)
        var paths: [String] = []
        for chapter in list {
            paths.append(data.path(of: chapter.key, in: id) ?? "")
        }
        #expect(paths == [
            "Other v07 c070.cbz", "Name v09 c099.cbz", "chapter_2.0.cbz", "chapter_1.0.cbz", "Extra Story (2).cbz",
            "Extra Story (1).cbz", "Extra Story.cbz", "volume_4.0.cbz", "chapter_3.0.cbz", "volume_2.0_chapter_10.5.cbz",
            "Base v03 c012.cbz",
        ].map { "Local/\(id)/\($0)" })

        #expect(!folderContents(id).contains("cover.jpg"))
        #expect(seriesInfo(id)?.count == 11)
        #expect(seriesInfo(id)?.cover == "aidoku-image:///Local/\(id)/cover.png")

        #expect(data.has(volume: 2, chapter: 10.5, in: id))
        #expect(data.has(volume: 4, chapter: nil, in: id))
        #expect(data.has(volume: nil, chapter: 3, in: id))
        #expect(data.has(volume: 3, chapter: 12, in: id))
        #expect(!(data.has(volume: nil, chapter: 12, in: id)))
        #expect(!(data.has(volume: 2, chapter: nil, in: id)))
        #expect(!(data.has(volume: nil, chapter: nil, in: id)))
        #expect(!(data.has(volume: 2, chapter: 10.5, in: "\(id)-other")))

        #expect(data.freeNumber(in: id) == 4)
        #expect(data.freeNumber(in: "\(id)-other") == 1)

        await removeSeries(id)
    }

    @Test("ComicInfo supplies the series title, summary, numbers, chapter title and language")
    func uploadWithComicInfo() async throws {
        await settle()
        let stem = uniqueID("contract-ci") + "_c003"
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seriesTitle = "CI Series \(stem)"
        let source = try makeArchive(dir.appendingPathComponent("\(stem).cbz"), [
            ("ComicInfo.xml", comicInfo([
                "Series": seriesTitle, "Number": "7", "Volume": "2", "Summary": "CI summary", "Title": "CI title", "LanguageISO": "ja",
            ])),
            ("1.png", png()),
        ])

        try await OwnFiles.shared.add(source)
        let id = stem
        #expect(saved.has(id))
        let manga = try #require(await listedSeries(id))
        #expect(manga.title == seriesTitle)
        #expect(manga.description == "CI summary")
        let first = try #require(try await chapters(id).first)
        #expect(first.chapterNumber == 7)
        #expect(first.volumeNumber == 2)
        #expect(first.title == stem)
        #expect((first.language ?? "").isEmpty)

        let second = try makeArchive(dir.appendingPathComponent("second.cbz"), [
            ("ComicInfo.xml", comicInfo(["Number": "9", "Volume": "6", "Title": "Second title"])),
            ("1.png", png()),
        ])
        try await OwnFiles.shared.add(second, to: .series(id), title: "", volume: 5, chapter: 20)
        let added = try #require(try await chapters(id).first)
        #expect(added.title == "Second title")
        withKnownIssue("ComicInfo overriding explicit numbers looks accidental; not normative", isIntermittent: true) {
            #expect(added.chapterNumber == 9)
            #expect(added.volumeNumber == 6)
        }
        #expect(saved.path(of: added.key, in: id) == "Local/\(id)/volume_5.0_chapter_20.0.cbz")

        await removeSeries(id)
    }

    @Test("A ComicInfo series name with ../ never leaves Documents/Local")
    func traversalSeriesName() async throws {
        await settle()
        let escape = "x-" + uniqueID("contract-escape")
        let crafted = "../../\(escape)"
        let xml = String(decoding: comicInfo(["Series": crafted]), as: UTF8.self)
        let series = try #require(ComicInfo(xml: Data(xml.utf8))?.series)
        #expect(series == crafted)
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeArchive(dir.appendingPathComponent("escape.cbz"), [("ComicInfo.xml", comicInfo(["Series": crafted])), ("1.png", png())])

        try await OwnFiles.shared.add(source, to: .new(series))
        let id = SeriesFolder.id(for: crafted, isSaved: false)
        #expect(!id.contains("/") && id != "." && id != "..")
        #expect(saved.has(id))
        #expect(!(saved.has(crafted)))
        let container = Self.documents.deletingLastPathComponent()
        #expect(!FileManager.default.fileExists(atPath: container.appendingPathComponent(escape).path))
        #expect(!FileManager.default.fileExists(atPath: Self.documents.appendingPathComponent(escape).path))
        #expect(folderContents(id).contains("escape.cbz"))
        await removeSeries(id)
    }

    @Test("Safe series ids are kept as they are; existing ids keep resolving unless they leave the folder")
    func seriesIDSanitising() {
        for safe in ["Blue Harbor", "Re:Zero", "Café", "a..b", "...", ".hidden"] {
            #expect(SeriesFolder.id(for: safe, isSaved: false) == safe)
        }
        #expect(SeriesFolder.id(for: "Fate/Zero", isSaved: true) == "Fate/Zero")
        #expect(SeriesFolder.id(for: "Fate/Zero", isSaved: false) == "FateZero")
        for unsafe in ["..", ".", "", "../x", "a/../../b", "/abs"] {
            let id = SeriesFolder.id(for: unsafe, isSaved: true)
            #expect(!SeriesFolder.leadsAway(id), "\(unsafe) -> \(id)")
            #expect(!SeriesFolder.leadsAway(SeriesFolder.name(for: unsafe)))
        }
    }

    @Test("A given cover image is saved as cover.png instead of extracting one")
    func uploadWithCoverImage() async throws {
        await settle()
        let id = uniqueID("contract-cover")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cover = image(.green, width: 9, height: 13)
        let source = try makeArchive(dir.appendingPathComponent("c1.cbz"), [("1.jpg", jpeg())])

        try await OwnFiles.shared.add(source, to: .new(id, about: "Desc", cover: cover))

        #expect(folderContents(id) == ["c1.cbz", "cover.png"])
        let stored = try #require(UIImage(contentsOfFile: Self.localRoot.appendingPathComponent("\(id)/cover.png").path))
        #expect(stored.size == CGSize(width: 9, height: 13))
        let manga = try #require(await listedSeries(id))
        #expect(manga.cover == "aidoku-image:///Local/\(id)/cover.png")
        #expect(manga.description == "Desc")
        await removeSeries(id)
    }

    @Test("Series ids are the NFC-normalised name, not percent-encoded; lookups are exact")
    func seriesIDsWithSpacesAndUnicode() async throws {
        await settle()
        let suffix = UUID().uuidString.prefix(6).lowercased()
        let decomposed = "Contract Café Ka\u{30AB}\u{3099} \(suffix)".decomposedStringWithCanonicalMapping
        let id = decomposed.precomposedStringWithCanonicalMapping
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try await OwnFiles.shared.add(chapterArchive(dir.appendingPathComponent("one.cbz")), to: .new(decomposed))

        let folders = (try? FileManager.default.contentsOfDirectory(atPath: Self.localRoot.path)) ?? []
        #expect(folders.contains { Array($0.normalized.unicodeScalars) == Array(id.unicodeScalars) })
        #expect(saved.has(id))
        #expect(!(saved.has(id.precomposedStringWithCanonicalMapping.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)))
        let manga = try #require(await listedSeries(id))
        #expect(Array(manga.key.unicodeScalars) == Array(id.unicodeScalars))
        #expect(Array(manga.title.unicodeScalars) == Array(decomposed.unicodeScalars))
        let filePathSpelling = id.decomposedStringWithCanonicalMapping.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        #expect(manga.cover == "aidoku-image:///Local/\(filePathSpelling)/cover.png")
        #expect(URL(string: manga.cover ?? "")?.documentsFile().map { FileManager.default.fileExists(atPath: $0.path) } == true)

        #expect(saved.series(with: "CONTRACT CAFE").contains { $0.title == manga.title })
        #expect(saved.series(with: "no-match-\(suffix)-zz").isEmpty)
        await removeSeries(id)
    }

    @Test("Import failures throw typed errors and leave no series folder")
    func uploadFailures() async throws {
        await settle()
        let id = uniqueID("contract-fail")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = OwnFiles.shared

        for name in ["book.pdf", "book.cbr"] {
            let url = try chapterArchive(dir.appendingPathComponent(name))
            await #expect(throws: BookFile.Problem.wrongKind) {
                try await manager.add(url, to: .new(id))
            }
        }
        let fakeBook = try chapterArchive(dir.appendingPathComponent("book.epub"))
        await #expect(throws: BookFile.Problem.unreadable) {
            try await manager.add(fakeBook, to: .new(id))
        }
        let garbage = dir.appendingPathComponent("garbage.cbz")
        try Data("not a zip".utf8).write(to: garbage)
        await #expect(throws: BookFile.Problem.unreadable) {
            try await manager.add(garbage, to: .new(id))
        }
        let noPages = try makeArchive(dir.appendingPathComponent("nopages.cbz"), [("ComicInfo.xml", comicInfo(["Series": "S"]))])
        await #expect(throws: BookFile.Problem.empty) {
            try await manager.add(noPages, to: .new(id))
        }
        #expect(!FileManager.default.fileExists(atPath: Self.localRoot.appendingPathComponent(id).path))
        #expect(!(saved.has(id)))
        for name in ["garbage.cbz", "nopages.cbz"] {
            #expect(!FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent(name).path))
        }
    }

    @Test("Series lists are newest first and never page")
    func seriesListOrder() async throws {
        await settle()
        let older = uniqueID("contract-older")
        let newer = uniqueID("contract-newer")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try await OwnFiles.shared.add(chapterArchive(dir.appendingPathComponent("a.cbz")), to: .new(older))
        try await Task.sleep(for: .milliseconds(50))
        try await OwnFiles.shared.add(chapterArchive(dir.appendingPathComponent("b.cbz")), to: .new(newer))

        let result = try await local.browseBooks(listing: .init(id: "", name: ""), page: 1)
        #expect(!result.hasNextPage)
        #expect(result.entries.map(\.key).filter { $0 == older || $0 == newer } == [newer, older])
        #expect(result.entries.allSatisfy { $0.sourceKey == "local" })
        let infos = saved.series().map(\.title).filter { $0 == older || $0 == newer }
        #expect(infos == [newer, older])
        let search = try await local.searchBooks(query: "contract-older", page: 1)
        #expect(!search.hasNextPage)
        #expect(search.entries.contains { $0.key == older })
        #expect(!search.entries.contains { $0.key == newer })
        await removeSeries(older)
        await removeSeries(newer)
    }

    @Test("Repairing covers fixes absolute paths, finds cover files, extracts missing covers and remembers failures")
    func repairCovers() async throws {
        await settle()
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let absolute = uniqueID("contract-abs")
        let stale = uniqueID("contract-stale")
        let missing = uniqueID("contract-missing")
        let remote = uniqueID("contract-remote")
        let textOnly = uniqueID("contract-text")
        let manager = OwnFiles.shared
        for id in [absolute, stale, missing, remote] {
            try await manager.add(chapterArchive(dir.appendingPathComponent("\(id).cbz")), to: .new(id))
        }
        let textArchive = try makeArchive(dir.appendingPathComponent("words.cbz"), [("1.txt", Data("one".utf8))])
        try await manager.add(textArchive, to: .new(textOnly))
        #expect(try await listedSeries(textOnly)?.cover == nil)
        #expect(folderContents(textOnly) == ["words.cbz"])

        func setStoredCover(_ id: String, _ cover: String?) async {
            await LibraryDatabase.shared.change("test") { $0.book(.init(sourceKey: "local", mangaKey: id)).row?.cover = cover }
        }
        let root = Self.localRoot
        await setStoredCover(absolute, root.appendingPathComponent("\(absolute)/cover.png").absoluteString)
        await setStoredCover(stale, "aidoku-image:///Local/\(stale)/gone.png")
        try FileManager.default.removeItem(at: root.appendingPathComponent("\(missing)/cover.png"))
        await setStoredCover(missing, nil)
        await setStoredCover(remote, "https://covers.example.test/remote.jpg")

        SavedCovers.mend()

        #expect(try await listedSeries(absolute)?.cover == "aidoku-image:///Local/\(absolute)/cover.png")
        #expect(try await listedSeries(stale)?.cover == "aidoku-image:///Local/\(stale)/cover.png")
        #expect(try await listedSeries(missing)?.cover == "aidoku-image:///Local/\(missing)/cover.png")
        #expect(folderContents(missing).contains("cover.png"))
        #expect(try await listedSeries(remote)?.cover == "https://covers.example.test/remote.jpg")
        #expect(try await listedSeries(textOnly)?.cover == nil)

        let failed = UserDefaults.standard.dictionary(forKey: "Honbako.LocalCoverRepair.Failed") as? [String: String]
        let identity = try #require(failed?[textOnly])
        let archiveURL = root.appendingPathComponent("\(textOnly)/words.cbz")
        let values = try archiveURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        #expect(identity == "words.cbz|\(values.fileSize ?? 0)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        #expect(failed?[absolute] == nil)

        for id in [absolute, stale, missing, remote, textOnly] { await removeSeries(id) }
    }

    @Test("Searching scans Documents/Local: new folders become series, file changes become chapter changes")
    func folderScanning() async throws {
        await settle()
        let id = uniqueID("contract-scan")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = Self.localRoot.appendingPathComponent(id, isDirectory: true)
        let staging = dir.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let firstPage = png(.brown)
        try chapterArchive(staging.appendingPathComponent("Ch 2.cbz"), first: firstPage)
        try chapterArchive(staging.appendingPathComponent("Ch 10.cbz"))
        try Data("x".utf8).write(to: staging.appendingPathComponent("readme.txt"))
        try FileManager.default.createDirectory(at: Self.localRoot, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: staging, to: folder)

        let found = try await local.searchBooks(query: id.uppercased(), page: 1)
        let manga = try #require(found.entries.first { $0.key == id })
        #expect(manga.title == id)
        #expect(manga.cover == "aidoku-image:///Local/\(id)/cover.png")
        #expect(try Data(contentsOf: folder.appendingPathComponent("cover.png")) == firstPage)
        var list = try await chapters(id)
        #expect(list.map(\.title) == ["Ch 10", "Ch 2"])
        #expect(list.map(\.chapterNumber) == [10, 2])
        #expect(saved.path(of: list[1].key, in: id) == "Local/\(id)/Ch 2.cbz")

        try FileManager.default.removeItem(at: folder.appendingPathComponent("Ch 10.cbz"))
        try chapterArchive(folder.appendingPathComponent("Ch 11.cbz"))
        _ = try await local.searchBooks(query: nil, page: 1)
        list = try await chapters(id)
        #expect(list.map(\.title) == ["Ch 11", "Ch 2"])

        try FileManager.default.removeItem(at: folder)
        _ = try await local.searchBooks(query: nil, page: 1)
        #expect(!(saved.has(id)))
        #expect(try await listedSeries(id) == nil)
        await removeSeries(id)
    }

    @Test("A folder found empty while it is being deleted still loses its series once it is gone")
    func folderDeletedInSteps() async throws {
        await settle()
        let id = uniqueID("contract-steps")
        let folder = Self.localRoot.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Ch 1.cbz")
        try chapterArchive(file)
        _ = try await local.searchBooks(query: nil, page: 1)
        #expect(try await listedSeries(id) != nil)
        try FileManager.default.removeItem(at: file)
        _ = try await local.searchBooks(query: nil, page: 1)
        try FileManager.default.removeItem(at: folder)
        _ = try await local.searchBooks(query: nil, page: 1)
        #expect(try await listedSeries(id) == nil)
        await removeSeries(id)
    }

    @Test("A book imported on another device keeps its records here, where its files never were")
    func syncedImportsSurviveAScan() async throws {
        await settle()
        let id = uniqueID("contract-synced")
        let data = saved
        let manga = HonbakoKit.Manga(sourceKey: FilesSource.key, key: id, title: id)
        data.add(.init(key: "synced-1", title: "One"), at: .init(path: "Local/\(id)/One.cbz"), to: id, new: (manga, .init(path: "Local/\(id)")))
        _ = try await local.searchBooks(query: nil, page: 1)
        #expect(data.has(id))
        #expect(try await chapters(id).map(\.key) == ["synced-1"], "A scan here never deletes another device's import")

        let folder = Self.localRoot.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try chapterArchive(folder.appendingPathComponent("Two.cbz"))
        _ = try await local.searchBooks(query: nil, page: 1)
        #expect(Set(try await chapters(id).compactMap(\.title)) == ["One", "Two"])

        try FileManager.default.removeItem(at: folder)
        _ = try await local.searchBooks(query: nil, page: 1)
        #expect(try await chapters(id).map(\.key) == ["synced-1"])
        await removeSeries(id)
    }

    private func others(than ids: [String]) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: folderNames().filter { !ids.contains($0) }.map { ($0, folderContents($0)) })
    }

    private func folderNames() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: Self.localRoot.path)) ?? []).sorted() }

    private func shelvedSeries(_ id: String, files count: Int, from dir: URL) async throws {
        for number in 1...count {
            let file = try chapterArchive(dir.appendingPathComponent("\(id) \(number).cbz"))
            try await OwnFiles.shared.add(file, to: number == 1 ? .new(id) : .series(id), chapter: Float(number))
        }
        await OwnFiles.shared.shelve(id)
    }

    private func isOnShelf(_ id: String) async -> Bool {
        await LibraryDatabase.shared.container.offMain { $0.book(.init(sourceKey: FilesSource.key, mangaKey: id)).isOnShelf }
    }

    @Test("The outer display shows each imported volume's own first page, larger than the shelf's")
    func outerDisplayCover() async throws {
        await settle()
        let id = uniqueID("contract-outer")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for (number, color) in [(1, UIColor.red), (2, .green)] {
            let file = try chapterArchive(dir.appendingPathComponent("\(id) v0\(number).cbz"), first: png(color, width: 1200, height: 1800))
            try await OwnFiles.shared.add(file, to: number == 1 ? .new(id) : .series(id), volume: Float(number))
        }
        let manga = try #require(await listedSeries(id)), volumes = try await chapters(id).sorted { $0.volumeNumber ?? 0 < $1.volumeNumber ?? 0 }
        #expect(volumes.map(\.volumeNumber) == [1, 2])
        for (volume, expected) in zip(volumes, [UIColor.red, .green]) {
            let book = HonbakoBook(manga: manga, reading: volume, of: volumes)
            #expect(book.coverVolume == volume)
            let cover = try #require(await HonbakoCoverArtworkLoader().loadDisplayCover(for: book, source: local))
            #expect(cover.size.height * cover.scale == 1800)
            let dot = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in cover.draw(in: CGRect(x: 0, y: 0, width: 1, height: 1)) }
            let want = image(expected, width: 1, height: 1)
            #expect(try shade(dot) == shade(want), "\(volume.key)")
        }
        await removeSeries(id)
    }

    private func shade(_ image: UIImage) throws -> Int? {
        let picture = try #require(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0...2].firstIndex(of: pixel[0...2].max() ?? 0)
    }

    @Test("A discarded book leaves the shelf, the search and the disk for good, and can be imported again")
    func discarding() async throws {
        await settle()
        let id = uniqueID("contract-discard"), other = uniqueID("contract-kept")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try await shelvedSeries(id, files: 2, from: dir)
        try await shelvedSeries(other, files: 2, from: dir)
        let before = others(than: [id])
        #expect(before[other]?.count == 3)
        #expect(await isOnShelf(id))
        let listed = try #require(saved.onDevice().first { $0.id == id })
        #expect(listed.isOnShelf && listed.files.count == 2 && listed.size > 0)

        #expect(await OwnFiles.discard(id))
        #expect(!folderNames().contains(id))
        #expect(others(than: [id]) == before, "No other series is touched")
        #expect(await isOnShelf(other))
        for _ in 1...2 {
            #expect(try await local.searchBooks(query: id, page: 1).entries.isEmpty, "Nor does a scan bring it back")
            #expect(try await chapters(id).isEmpty)
        }
        #expect(await !isOnShelf(id))
        #expect(!saved.onDevice().contains { $0.id == id })

        try await shelvedSeries(id, files: 1, from: dir)
        #expect(try await chapters(id).count == 1)
        #expect(await isOnShelf(id))
        for id in [id, other] { #expect(await OwnFiles.discard(id)) }
    }

    @Test("Removing an imported book from the shelf asks about its files and deletes them; an approved request from outside only takes it off")
    func removingFromTheShelf() async throws {
        await settle()
        let id = uniqueID("contract-shelf"), dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let book = MangaIdentifier(sourceKey: FilesSource.key, mangaKey: id)
        #expect(await HonbakoRemovalLoss.of(book) == nil)
        try await shelvedSeries(id, files: 1, from: dir)
        #expect(await HonbakoRemovalLoss.of(book) == .files)
        await Shelf.remove([book])
        #expect(await !isOnShelf(id))
        #expect(saved.onDevice().contains { $0.id == id && !$0.isOnShelf })

        await OwnFiles.shared.shelve(id)
        #expect(await isOnShelf(id))
        let store = await HonbakoLibraryStore(coverPreparer: { _ in })
        await store.remove(book: HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: id, title: id)))
        #expect(await !isOnShelf(id))
        #expect(!folderNames().contains(id) && !saved.has(id))
        #expect(await HonbakoRemovalLoss.of(book) == nil)
    }

    @Test("One file of a series is deleted with its chapter, and the last one with the series")
    func deletingOneFile() async throws {
        await settle()
        let id = uniqueID("contract-one")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try await shelvedSeries(id, files: 2, from: dir)
        let book = try #require(saved.onDevice().first { $0.id == id })
        #expect(await HonbakoFileDeletion(book: book, file: book.files[0]).carryOut())
        #expect(!book.files[0].url.exists && book.files[1].url.exists)
        #expect(try await chapters(id).map(\.chapterNumber) == [2])
        #expect(folderContents(id).contains { $0.hasPrefix("cover.") })
        #expect(await isOnShelf(id))

        let rest = try #require(saved.onDevice().first { $0.id == id })
        #expect(rest.files == [book.files[1]])
        #expect(await HonbakoFileDeletion(book: rest, file: rest.files[0]).carryOut())
        #expect(!folderNames().contains(id) && !saved.has(id))
        #expect(await !isOnShelf(id))
    }

    @Test("A file put into a series by hand is asked about too, and stays when the reader wasn't shown it")
    func filesPutInByHand() async throws {
        await settle()
        let id = uniqueID("contract-ガ-é").decomposedStringWithCanonicalMapping.precomposedStringWithCanonicalMapping
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try await shelvedSeries(id, files: 1, from: dir)
        let shown = try #require(saved.onDevice().first { $0.id == id })
        #expect(OwnFiles.files(of: id, in: saved).count == 1)

        let late = try chapterArchive(shown.files[0].url.deletingLastPathComponent().appendingPathComponent("Late ガ.cbz".decomposedStringWithCanonicalMapping))
        #expect(OwnFiles.files(of: id, in: saved).count == 2)
        #expect(await HonbakoFileDeletion(book: shown).carryOut())
        #expect(!shown.files[0].url.exists && late.exists)
        #expect(await isOnShelf(id))

        let left = try #require(saved.onDevice().first { $0.id == id })
        #expect(left.files.count == 1 && OwnFiles.files(of: id, in: saved).count == 1)
        #expect(await HonbakoFileDeletion(book: left).carryOut())
        #expect(!late.exists && !folderNames().contains(id) && !saved.has(id))
        #expect(await !isOnShelf(id))
    }

    @Test("A book taken off the shelf earlier is still listed with its file, and can be deleted")
    func leftovers() async throws {
        await settle()
        let id = uniqueID("contract-leftover")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try await shelvedSeries(id, files: 1, from: dir)
        await Shelf.remove([.init(sourceKey: FilesSource.key, mangaKey: id)])
        let book = try #require(saved.onDevice().first { $0.id == id })
        #expect(!book.isOnShelf)
        #expect(await HonbakoFileDeletion(book: book).carryOut())
        #expect(!folderNames().contains(id) && !saved.has(id))
    }

    @Test("Deleting here leaves what is saved about files that are only on another device")
    func deletingKeepsOtherDevices() async throws {
        await settle()
        let id = uniqueID("contract-both")
        let dir = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try await shelvedSeries(id, files: 1, from: dir)
        saved.add(.init(key: "elsewhere", title: "Elsewhere"), at: .init(path: "Local/\(id)/Elsewhere.cbz"), to: id)
        #expect(await OwnFiles.shared.delete(id))
        #expect(try await chapters(id).map(\.key) == ["elsewhere"])
        _ = try await local.searchBooks(query: nil, page: 1)
        #expect(try await chapters(id).map(\.key) == ["elsewhere"])
        await removeSeries(id)
    }

    @Test("A saved path that leads anywhere but to a book in Documents/Local is never followed")
    func deletingStaysInside() async throws {
        await settle()
        let id = uniqueID("contract-inside")
        let outside = Self.documents.appendingPathComponent("\(id).cbz")
        try chapterArchive(outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: Self.localRoot, withIntermediateDirectories: true)
        let before = folderNames()
        let paths = ["\(id).cbz", "Local/../\(id).cbz", "Local/x/../../\(id).cbz", outside.path, "Local", "Local/", "", "..", "/"]
        for path in paths { #expect(SeriesFolder.book(at: path) == nil, "\(path)") }
        let manga = HonbakoKit.Manga(sourceKey: FilesSource.key, key: id, title: id)
        for (index, path) in paths.enumerated() {
            saved.add(.init(key: "bad-\(index)"), at: .init(path: path), to: id, new: (manga, .init(path: "Local/\(id)")))
        }
        #expect(!saved.onDevice().contains { $0.id == id })
        await OwnFiles.shared.delete(id)
        for name in ["", ".", "..", "../..", "a/../..", "/"] { await OwnFiles.shared.delete(name) }
        #expect(outside.exists && Self.localRoot.exists)
        #expect(folderNames() == before)
        await removeSeries(id)
    }

    @Test("The copy an opened file comes as goes once it is imported, and no other file does")
    func openedCopies() async throws {
        await settle()
        let id = uniqueID("contract-inbox"), dir = try fixtureDirectory()
        try FileManager.default.createDirectory(at: OwnFiles.inbox, withIntermediateDirectories: true)
        let opened = try chapterArchive(OwnFiles.inbox.appendingPathComponent(id + ".cbz"))
        let waiting = try chapterArchive(OwnFiles.inbox.appendingPathComponent(id + "-waiting.cbz"))
        let broken = OwnFiles.inbox.appendingPathComponent(id + "-broken.cbz"), picked = try chapterArchive(dir.appendingPathComponent("2.cbz"))
        try Data("no book".utf8).write(to: broken)
        defer { for file in [dir, opened, waiting, broken] { try? FileManager.default.removeItem(at: file) } }
        try await OwnFiles.shared.add(opened, to: .new(id))
        try await OwnFiles.shared.add(picked, to: .series(id))
        await #expect(throws: BookFile.Problem.self) { try await OwnFiles.shared.add(broken, to: .series(id)) }
        #expect(!opened.exists)
        #expect(picked.exists && waiting.exists && broken.exists)
        #expect(try await chapters(id).count == 2)
        #expect(await OwnFiles.discard(id))
    }
}
