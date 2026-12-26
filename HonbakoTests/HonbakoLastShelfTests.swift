@testable import Honbako
import Foundation
import HonbakoKit
import Testing

struct HonbakoLastShelfTests {
    @Test("Every part of a book survives being kept for the next launch")
    func roundTrip() throws {
        try withFile { file in
            let day = Date(timeIntervalSince1970: 1_700_000_000.25)
            let book = HonbakoBook(manga: .init(sourceKey: "s", key: "日本語/a?b", title: "Title", description: "Words",
                    cover: "https://example.com/a.jpg", authors: ["Author"], artists: ["Artist"], tags: [], url: URL(string: "https://example.com/a"),
                    viewer: .webtoon, contentRating: .suggestive, status: .completed, nextUpdateTime: 5, updateStrategy: .never),
                chapterLabel: "Vol. 2", pageLabel: "Page 3 of 9", progress: 1.0 / 3, isInLibrary: true, lastRead: day,
                bookmark: HonbakoBookmarkSnapshot(chapterKey: "c", page: 3, completed: false), resumeDeviceLabel: "iPad", lastReadPage: 3,
                releaseDate: day, releaseYear: 1999, unreadChapterCount: 4, readChapterCount: 2, latestUnreadChapterDate: day,
                finishedReadingAt: day, volumeCount: 6,
                formats: [.cbz, .epub], lastReadChapter: .init(key: "c", volumeNumber: 2, chapterNumber: 1.1, title: "Two",
                    language: "en", scanlators: ["G"], thumbnail: "t", locked: true, dateUploaded: Date(timeIntervalSince1970: 1_600_000_000)),
                userTags: ["Later"])
            let shelf = HonbakoLastShelf(file: file, edition: "1")
            shelf.save(.init(saved: [book], recent: [], userTags: ["Later", "Unused"]), readAt: shelf.changeCount)
            #expect(shelf.isCurrent)
            let kept = try #require(HonbakoLastShelf(file: file, edition: "1").load())
            #expect(kept.saved == [book])
            #expect(kept.userTags == ["Later", "Unused"])
        }
    }

    @Test("A change deletes the kept shelf at once, and a read from before it is not kept")
    func onlyKeptWhileTrue() throws {
        try withFile { file in
            let shelf = HonbakoLastShelf(file: file, edition: "1")
            let before = shelf.changeCount
            shelf.save(library, readAt: before)
            #expect(FileManager.default.fileExists(atPath: file.path))
            shelf.libraryChanged()
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(!shelf.isCurrent)
            shelf.save(library, readAt: before)
            #expect(shelf.load() == nil, "The read may have missed the change")
            shelf.save(library, readAt: shelf.changeCount)
            #expect(shelf.load()?.saved == library.saved)
        }
    }

    @Test("The first change after a launch deletes the shelf the last launch kept")
    func deletesTheLastLaunchs() throws {
        try withFile { file in
            let last = HonbakoLastShelf(file: file, edition: "1")
            last.save(library, readAt: last.changeCount)
            let next = HonbakoLastShelf(file: file, edition: "1")
            #expect(next.load()?.saved == library.saved)
            next.libraryChanged()
            #expect(next.load() == nil)
        }
    }

    @Test("A shelf written by another build or in another language is not shown")
    func otherEditions() throws {
        try withFile { file in
            let old = HonbakoLastShelf(file: file, edition: "1|en")
            old.save(library, readAt: old.changeCount)
            #expect(HonbakoLastShelf(file: file, edition: "2|en").load() == nil)
            #expect(HonbakoLastShelf(file: file, edition: "1|ja").load() == nil)
            try Data("{".utf8).write(to: file)
            #expect(old.load() == nil)
        }
    }

    @Test("The last launch's file goes once the library is read, but not one written since")
    func forgetsTheLastLaunch() throws {
        try withFile { file in
            let last = HonbakoLastShelf(file: file, edition: "1")
            last.save(library, readAt: last.changeCount)
            let next = HonbakoLastShelf(file: file, edition: "1")
            next.forgetLastLaunch()
            #expect(next.load() == nil)
            next.save(library, readAt: next.changeCount)
            next.forgetLastLaunch()
            #expect(next.load()?.saved == library.saved)
        }
    }

    private static let key = "3f0c9a52-1d7e-4b6a-9c1e-placeholder"

    private func served(by source: String, base: String = "https://books.invalid/kavita/", key: String = key) throws -> HonbakoBook {
        let base = try #require(URL(string: base))
        let volume = HonbakoKit.Chapter(key: "7", volumeNumber: 1, thumbnail: base.absoluteString + "api/image/chapter-cover?" + ServerCall.written(["chapterId": "7", "apiKey": key]),
            url: base.appendingPathComponent("library/1/series/12/chapter/7"))
        return try HonbakoBook(manga: KavitaAnswers.series(["id": 12, "name": "Served", "libraryId": 1], of: source, at: base, key: key),
                           isInLibrary: true, lastReadChapter: volume)
    }

    private func withServer(_ body: (String) throws -> Void) rethrows {
        let source = "kavita.shelf-\(UUID().uuidString)"
        HonbakoSecrets.set(Self.key, forKey: source + ".apiKey")
        UserDefaults.standard.set("https://books.invalid/kavita", forKey: source + ".server")
        defer {
            HonbakoSecrets.remove(forKey: source + ".apiKey")
            UserDefaults.standard.removeObject(forKey: source + ".server")
            UserDefaults.standard.removeObject(forKey: source + ".mirrors")
        }
        try body(source)
    }

    @Test("A server's key is not in the file, and its covers come back whole")
    func serverKey() throws {
        try withServer { source in
            try withFile { file in
                let books = [try served(by: source)] + library.saved
                #expect(books[0].manga.cover?.contains(Self.key) == true)
                let shelf = HonbakoLastShelf(file: file, edition: "1")
                shelf.save(.init(saved: books, recent: []), readAt: shelf.changeCount)
                #expect(try !String(contentsOf: file, encoding: .utf8).contains(Self.key))
                #expect(shelf.load()?.saved == books)
            }
        }
    }

    @Test("A key goes back only into an address on the server it is for")
    func otherServer() throws {
        try withServer { source in
            try withFile { file in
                let shelf = HonbakoLastShelf(file: file, edition: "1")
                shelf.save(.init(saved: [try served(by: source)], recent: []), readAt: shelf.changeCount)
                UserDefaults.standard.set("https://other.invalid", forKey: source + ".server")
                #expect(shelf.load() == nil)
                UserDefaults.standard.set(["https://books.invalid/kavita"], forKey: source + ".mirrors")
                #expect(shelf.load() != nil)
                HonbakoSecrets.remove(forKey: source + ".apiKey")
                #expect(shelf.load() == nil, "A cover that can't be asked for would be stored in place of the real one")
            }
        }
    }

    @Test("An older key, or one of a source that shouldn't have any, keeps the shelf out of the file")
    func unknownKeys() throws {
        try withServer { source in
            for book in [try served(by: source, key: "another-placeholder-key"), try served(by: "other.source")] {
                try expectNotKept(book)
            }
        }
    }

    @Test("An address that may hold a login keeps the shelf out of the file", arguments: [
        "https://reader:placeholder@books.invalid/a.jpg", "https://books.invalid/a.jpg?token=1", "https://books.invalid/a.jpg?X-Amz-Signature=ab",
        "https://books.invalid/a.jpg?t=3f0c9a521d7e4b6a9c1e", "https://books.invalid/a.jpg?3f0c9a521d7e4b6a9c1e",
        "https://books.invalid/eyJhbGciOi/a.jpg", "https://img.invalid/?url=https%3A%2F%2Fbooks.invalid%2Fa.jpg%3Ftoken%3Dab&w=300",
        "https://books.invalid/a.jpg#3f0c9a521d7e4b6a9c1e", "https://books.invalid/<key>/a.jpg"
    ])
    func privateAddresses(address: String) throws {
        try expectNotKept(HonbakoBook(manga: .init(sourceKey: "s", key: "k", title: "Kept", cover: address)))
        try expectNotKept(HonbakoBook(manga: .init(sourceKey: "s", key: "k", title: "Kept"),
                                      lastReadChapter: .init(key: "c", thumbnail: address)))
    }

    @Test("Sizes, versions, dates and files on this device say nothing private", arguments: [
        "https://books.invalid/a.jpg", "https://books.invalid/a.jpg?w=300&q=75&v=12", "https://books.invalid/a.jpg?1712345678901234567",
        "https://books.invalid/a.jpg?t=2024-05-01", "https://img.invalid/?url=https%3A%2F%2Fbooks.invalid%2Fa.jpg&w=300",
        "aidoku-image:///Local/%E6%BC%AB%E7%94%BB%20one/cover.png", ""
    ])
    func harmlessAddresses(address: String) throws {
        try withFile { file in
            let book = HonbakoBook(manga: .init(sourceKey: "s", key: "k", title: "Kept", cover: address),
                                   lastReadChapter: .init(key: "c", thumbnail: address))
            let shelf = HonbakoLastShelf(file: file, edition: "1")
            shelf.save(.init(saved: [book], recent: []), readAt: shelf.changeCount)
            #expect(shelf.load()?.saved == [book])
        }
    }

    private func expectNotKept(_ book: HonbakoBook, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try withFile { file in
            let last = HonbakoLastShelf(file: file, edition: "1")
            last.save(library, readAt: last.changeCount)
            let shelf = HonbakoLastShelf(file: file, edition: "1")
            shelf.save(.init(saved: library.saved + [book], recent: []), readAt: shelf.changeCount)
            #expect(!FileManager.default.fileExists(atPath: file.path), sourceLocation: sourceLocation)
            #expect(shelf.isCurrent, sourceLocation: sourceLocation)
            shelf.libraryChanged()
            #expect(!shelf.isCurrent, sourceLocation: sourceLocation)
        }
    }

    private var library: HonbakoLibrarySnapshot {
        .init(saved: [HonbakoBook(manga: .init(sourceKey: "s", key: "k", title: "Kept"), isInLibrary: true)], recent: [])
    }

    private func withFile(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("last-shelf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder.appendingPathComponent("shelf.json"))
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left.allSatisfy { $0 == "shelf.json" })
    }
}
