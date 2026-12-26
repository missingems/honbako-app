@testable import Honbako
import HonbakoKit
import Foundation
import os
import Testing

struct HonbakoJavaExtensionNotesTests {
    private let folder = URL.temporaryDirectory.appending(path: "notes-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let source = "java.1", book = "/manga/one"

    private func notes(limit: Int = 1000, writes: Bool = true) -> JavaExtensionNotes {
        .init(directory: folder, limit: limit, mayWrite: { writes })
    }

    private func chapter(_ url: String, _ memo: String?) -> JavaBridge.Chapter {
        .init(url: url, name: url, number: nil, uploadedAt: nil, scanlator: nil, memo: memo)
    }

    private actor Extension {
        static let refusal = SourceError.message("Refresh the chapter list.")
        private(set) var asked: [String?] = []
        private(set) var listed = 0
        func pages(_ note: String?) throws -> [String] {
            asked.append(note)
            guard let note else { throw Self.refusal }
            return [note]
        }
        func list() { listed += 1 }
    }

    @Test("Notes travel both ways between the app and the extension")
    func coding() throws {
        var request = JavaBridgeRequest(operation: "pages", extensionPath: "/x.jar")
        request.chapter = .init(url: "chapter-1", name: "1", memo: #"{"path":"/one/"}"#)
        request.manga = .init(url: book, title: "One")
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect((json["chapter"] as? [String: Any])?["memo"] as? String == #"{"path":"/one/"}"#)
        #expect((json["manga"] as? [String: Any])?.keys.contains("memo") == false)

        let answer = #"""
        {"ok":true,"result":{"manga":{"url":"/manga/one","title":"One","memo":"{\"id\":\"42\"}"},"chapters":[
        {"url":"a","name":"A","memo":"{\"path\":\"/one/\"}"},{"url":"b","name":"B","memo":null},{"url":"c","name":"C"}]}}
        """#
        let update = try #require(JSONDecoder().decode(JavaBridgeResponse<JavaBridge.MangaUpdate>.self, from: Data(answer.utf8)).result)
        #expect(update.manga.memo == #"{"id":"42"}"#)
        #expect(update.chapters.map(\.memo) == [#"{"path":"/one/"}"#, nil, nil])
    }

    @Test("A book's notes are there after the app was closed")
    func relaunch() async {
        defer { folder.erase() }
        await notes().keep(manga: "book", chapters: [chapter("a", "first"), chapter("b", nil)], of: book, from: source)
        let next = notes()
        #expect(await next.note(onManga: book, from: source) == "book")
        #expect(await next.note(onChapter: "a", of: book, from: source) == "first")
        #expect(await next.note(onChapter: "b", of: book, from: source) == nil)
        #expect(await !next.knowsChapters(of: book, from: source))
        #expect(await next.note(onChapter: "a", of: book, from: "java.2") == nil)
        #expect(await next.note(onChapter: "a", of: "/manga/two", from: source) == nil)
    }

    @Test("A newer list replaces the notes; an empty one or only the details don't")
    func replacing() async {
        defer { folder.erase() }
        let notes = notes()
        await notes.keep(manga: "book", chapters: [chapter("a", "1"), chapter("b", "2")], of: book, from: source)
        await notes.keep(manga: nil, chapters: [], of: book, from: source)
        await notes.keep(manga: nil, chapters: nil, of: book, from: source)
        #expect(await notes.note(onManga: book, from: source) == "book")
        #expect(await notes.note(onChapter: "b", of: book, from: source) == "2")
        await notes.keep(manga: "newer", chapters: [chapter("a", "3")], of: book, from: source)
        #expect(await self.notes().note(onManga: book, from: source) == "newer")
        #expect(await self.notes().note(onChapter: "a", of: book, from: source) == "3")
        #expect(await self.notes().note(onChapter: "b", of: book, from: source) == nil)
    }

    @Test("The note on a book found in a search is used, and kept once the book is opened")
    func listing() async {
        defer { folder.erase() }
        let notes = notes()
        await notes.list([.init(url: book, title: "One", cover: nil, author: nil, artist: nil, description: nil, status: nil,
                                genre: nil, memo: "found")], from: source)
        #expect(await notes.note(onManga: book, from: source) == "found")
        #expect(folder.files.isEmpty)
        await notes.keep(manga: nil, chapters: nil, of: book, from: source)
        #expect(await self.notes().note(onManga: book, from: source) == "found")
    }

    @Test("Nothing is written for books without notes, or in Incognito Mode")
    func writing() async {
        defer { folder.erase() }
        let plain = notes()
        await plain.keep(manga: nil, chapters: [chapter("a", nil)], of: book, from: source)
        #expect(await plain.knowsChapters(of: book, from: source))
        let incognito = notes(writes: false)
        await incognito.keep(manga: "book", chapters: [chapter("a", "1")], of: book, from: source)
        #expect(await incognito.note(onChapter: "a", of: book, from: source) == "1")
        #expect(folder.files.isEmpty)
    }

    @Test("Only the notes of the books followed last are kept")
    func limit() async throws {
        defer { folder.erase() }
        let notes = notes(limit: 2)
        for (age, name) in [(3, "one"), (2, "two")] {
            await notes.keep(manga: name, chapters: nil, of: name, from: source)
            let file = try #require(folder.filesNewestFirst.first)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-Double(age) * 60)], ofItemAtPath: file.path)
        }
        await notes.keep(manga: "one", chapters: nil, of: "one", from: source)
        await notes.keep(manga: "three", chapters: nil, of: "three", from: source)
        #expect(folder.files.count == 2)
        #expect(await self.notes().note(onManga: "one", from: source) == "one")
        #expect(await self.notes().note(onManga: "two", from: source) == nil)
        #expect(await self.notes().note(onManga: "three", from: source) == "three")
    }

    @Test("A chapter's pages are asked for with its note")
    func pages() async throws {
        defer { folder.erase() }
        let notes = notes(), other = Extension()
        await notes.keep(manga: nil, chapters: [chapter("a", "note")], of: book, from: source)
        let pages = try await notes.pages(ofChapter: "a", of: book, from: source) { try await other.pages($0) }
            askForChapters: { await other.list() }
        #expect(pages == ["note"])
        #expect(await other.asked == ["note"])
        #expect(await other.listed == 0)
    }

    @Test("A book saved before notes were kept opens: its chapters are asked for once more")
    func repairing() async throws {
        defer { folder.erase() }
        let notes = notes(), other = Extension(), chapters = [chapter("a", "note"), chapter("b", "other")]
        for (key, note) in [("a", "note"), ("b", "other")] {
            let pages = try await notes.pages(ofChapter: key, of: book, from: source) { try await other.pages($0) } askForChapters: {
                await other.list()
                await notes.keep(manga: nil, chapters: chapters, of: self.book, from: self.source)
            }
            #expect(pages == [note])
        }
        #expect(await other.asked == [nil, "note", "other"])
        #expect(await other.listed == 1)
    }

    @Test("An extension that puts no notes on chapters is asked for them once, and its own failure is reported")
    func withoutNotes() async {
        defer { folder.erase() }
        let notes = notes(), other = Extension()
        for _ in 0..<3 {
            await #expect(throws: Extension.refusal) {
                try await notes.pages(ofChapter: "a", of: book, from: source) { try await other.pages($0) } askForChapters: {
                    await other.list()
                    await notes.keep(manga: nil, chapters: [self.chapter("a", nil)], of: self.book, from: self.source)
                }
            }
        }
        #expect(await other.listed == 1)
        #expect(await other.asked.count == 3)
    }

    @Test("A chapter that came from another device after the notes were kept is repaired too")
    func laterChapter() async throws {
        defer { folder.erase() }
        await notes().keep(manga: nil, chapters: [chapter("a", "note")], of: book, from: source)
        let notes = notes(), other = Extension()
        let pages = try await notes.pages(ofChapter: "b", of: book, from: source) { try await other.pages($0) } askForChapters: {
            await other.list()
            await notes.keep(manga: nil, chapters: [self.chapter("a", "note"), self.chapter("b", "new")], of: self.book, from: self.source)
        }
        #expect(pages == ["new"])
        #expect(await other.listed == 1)
    }

    @Test("Chapters aren't asked for when Honbako stopped the request itself, or the site can't be reached",
          arguments: [JavaExtensionRuntime.failure(errorType: "cloudflare", error: nil), JavaExtensionRuntime.failure(errorType: JavaExtensionRuntime.timeoutType, error: nil),
                      JavaExtensionRuntime.failure(errorType: "sandboxUnavailable", error: nil), SourceError.message(JavaExtensionRuntime.unavailableMessage), URLError(.timedOut), CancellationError()] as [any Error])
    func otherFailures(_ failure: any Error) async {
        let notes = notes(), other = Extension()
        await #expect(throws: (any Error).self) {
            try await notes.pages(ofChapter: "a", of: book, from: source) { _ -> [String] in throw failure } askForChapters: { await other.list() }
        }
        #expect(await other.listed == 0)
    }

    @Test("When asking for the chapters fails too, the first failure is the one reported")
    func failingRepair() async {
        let notes = notes(), other = Extension()
        await #expect(throws: Extension.refusal) {
            try await notes.pages(ofChapter: "a", of: book, from: source) { try await other.pages($0) }
                askForChapters: { throw SourceError.message("HTTP error 500") }
        }
        #expect(await other.asked == [nil])
    }

    private final class Bridge: Sendable {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let chapters = OSAllocatedUnfairLock<[JavaBridgeRequest.ChapterReference]>(initialState: [])
        func answer(_ request: JavaBridgeRequest) throws -> String {
            asked.withLock { $0.append(request.operation) }
            if let chapter = request.chapter { chapters.withLock { $0.append(chapter) } }
            switch request.operation {
                case "search": return #"{"ok":true,"result":{"entries":[{"url":"/manga/one","title":"One","memo":"{\"id\":\"42\"}"}],"hasNextPage":false}}"#
                case "update":
                    #expect(request.manga?.url == "/manga/one")
                    let memo = request.manga?.memo.map { String(decoding: try! JSONEncoder().encode($0), as: UTF8.self) } ?? "null"
                    return #"""
                    {"ok":true,"result":{"manga":{"url":"/manga/one","title":"One","status":1,"memo":\#(memo)},"chapters":[
                    {"url":"chapter-1","name":"Chapter 1","number":1.5,"uploadedAt":1700000000123,"scanlator":"The Group","memo":"{\"mangaPath\":\"/manga/one/\"}"}]}}
                    """#
                case "pages":
                    guard request.chapter?.memo == #"{"mangaPath":"/manga/one/"}"# else {
                        return #"{"ok":false,"errorType":"java.lang.IllegalStateException","error":"Refresh the chapter list."}"#
                    }
                    return #"{"ok":true,"result":{"pages":[{"index":0,"url":"","imageUrl":"https://images.example/1.jpg"}]}}"#
                default: throw SourceError.unavailable
            }
        }
    }

    private func runner() -> JavaExtensionRunner {
        .init(packageName: "com.example.notes", source: .init(id: "1", name: "Example", language: "en", supportsLatest: false,
                                                              baseUrl: "https://example.com", headers: nil), notes: notes())
    }

    @Test("A book found, added and opened, also after the app was closed")
    func opening() async throws {
        defer { folder.erase() }
        let bridge = Bridge()
        try await JavaExtensionRuntime.$standIn.withValue({ try bridge.answer($0) }) {
            let first = runner()
            let found = try #require(try await first.searchBooks(query: "one \(UUID().uuidString)", page: 1, filters: []).entries.first)
            let manga = try await first.refreshBook(manga: found, needsDetails: true, needsChapters: true)
            let chapter = try #require(manga.chapters?.first)
            #expect(try await first.loadPages(manga: manga, chapter: chapter).count == 1)
            let sent = try #require(bridge.chapters.withLock { $0.last })
            #expect(sent.number == 1.5 && sent.scanlator == "The Group" && sent.uploadedAt == 1_700_000_000_123)
            #expect(try await runner().loadPages(manga: manga, chapter: chapter).count == 1)
        }
        #expect(bridge.asked.withLock { $0 } == ["search", "update", "pages", "pages"])
        #expect(await notes().note(onManga: book, from: source) == #"{"id":"42"}"#)
    }

    @Test("A book added with an earlier version opens the first time")
    func openingAnOldBook() async throws {
        defer { folder.erase() }
        let bridge = Bridge()
        let manga = HonbakoKit.Manga(sourceKey: source, key: book, title: "One")
        try await JavaExtensionRuntime.$standIn.withValue({ try bridge.answer($0) }) {
            let pages = try await runner().loadPages(manga: manga, chapter: .init(key: "chapter-1", title: "Chapter 1"))
            #expect(pages.first?.address?.absoluteString == "https://images.example/1.jpg")
            #expect(try await runner().loadPages(manga: manga, chapter: .init(key: "chapter-1")).count == 1)
        }
        #expect(bridge.asked.withLock { $0 } == ["pages", "update", "pages", "pages"])
    }

    @Test("A chapter goes back with its number, date and group, and without a date no clock could show")
    func chapterReference() {
        let date = Date(timeIntervalSince1970: 1_700_000_000.123)
        let known = JavaExtensionRunner.reference(to: .init(key: "a", chapterNumber: 2, title: "A", scanlators: ["B"], dateUploaded: date), note: "{}")
        #expect(known.number == 2 && known.uploadedAt == 1_700_000_000_123 && known.scanlator == "B" && known.memo == "{}")
        for odd in [Double(Int64.max) / 1000, .infinity, .nan] {
            #expect(JavaExtensionRunner.reference(to: .init(key: "a", dateUploaded: Date(timeIntervalSince1970: odd)), note: nil).uploadedAt == nil)
        }
    }
}
