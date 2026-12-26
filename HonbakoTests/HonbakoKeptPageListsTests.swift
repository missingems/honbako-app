@testable import Honbako
import Foundation
import HonbakoKit
import os
import Testing

@MainActor
struct HonbakoKeptPageListsTests {
    @Test("A book opens at once from a kept list when the pages at its place are on this device")
    func opensAtOnce() async throws {
        let rig = try await Rig(kept: pages(10), held: [4, 5, 6])
        defer { rig.end() }
        await rig.site.hold()
        #expect(try await rig.open(at: 5) == pages(10), "Without waiting for the site")
        try await wait { await rig.site.asked == 1 }
        #expect(HonbakoChapterAvailability.shared.state(for: rig.key) == .available)
        #expect(try await rig.read() == pages(10), "The reader has the list the opening found")
        await rig.site.release()
        #expect(await rig.site.asked == 1, "One question, as without a kept list")
    }

    @Test("Without the page's picture, its neighbour's or a long enough list, the source is waited for", arguments: [
        (held: [5, 6], landing: 5), (held: [4, 5], landing: 5), (held: [], landing: 1), (held: Array(1...10), landing: 11)
    ])
    func waitsWithoutPictures(held: [Int], landing: Int) async throws {
        let rig = try await Rig(kept: pages(10), held: held, today: pages(12))
        defer { rig.end() }
        #expect(try await rig.open(at: landing) == pages(12))
    }

    @Test("At either end of a chapter only the pages there are have to be here")
    func opensAtTheEnds() async throws {
        for (held, landing) in [([1, 2], 1), ([9, 10], 10)] {
            let rig = try await Rig(kept: pages(10), held: held)
            defer { rig.end() }
            await rig.site.hold()
            #expect(try await rig.open(at: landing).count == 10)
            await rig.site.release()
        }
    }

    @Test("A list of another length than the chapter was last read with waits for the source")
    func anotherLength() async throws {
        let rig = try await Rig(kept: pages(10), held: Array(1...10), today: pages(12))
        defer { rig.end() }
        #expect(try await rig.open(at: 5, length: 12) == pages(12), "Read to page 5 of 12 on another device")
        let same = try await Rig(kept: pages(10), held: Array(1...10), today: pages(12))
        defer { same.end() }
        #expect(try await same.open(at: 5, length: 10) == pages(10))
    }

    @Test("A list of one picture is neither kept nor opened: a site that is down answers like that")
    func onePicture() async throws {
        let rig = try await Rig(kept: pages(1), held: [1], today: pages(20, folder: "today"))
        defer { rig.end() }
        #expect(await rig.lists.list(for: rig.key) == nil)
        await rig.lists.keep(pages(2), for: rig.key)
        let file = try #require(rig.folder.files.first { $0.pathExtension == "json" })
        var kept = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        kept["pages"] = (kept["pages"] as? [Any])?.prefix(1).map { $0 }
        try JSONSerialization.data(withJSONObject: kept).write(to: file)
        #expect(try await rig.open(at: 1) == pages(20, folder: "today"))
    }

    @Test("One picture where there were many leaves the pages shown, and the list they came from, as they are")
    func onePictureInstead() async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2], today: pages(1))
        defer { rig.end() }
        #expect(try await rig.open(at: 1) == pages(10))
        _ = await rig.cache.address(of: address(7), context: nil)
        #expect(rig.cache.standing(of: rig.key) == nil, "The chapter ends where it did")
        #expect(try await rig.read() == pages(10))
        #expect(await rig.lists.list(for: rig.key) == pages(10))
        let away = try await Rig(kept: pages(10), held: [], today: pages(1))
        defer { away.end() }
        #expect(try await away.open(at: 1) == pages(1))
        try await Task.sleep(for: .milliseconds(100))
        #expect(await away.lists.list(for: away.key) == pages(10))
    }

    @Test("Another version of the source, another language and an old list don't count")
    func matchesExactly() async throws {
        let rig = try await Rig(kept: pages(10), held: Array(1...10), today: pages(12))
        defer { rig.end() }
        for key in [rig.key(version: 2), rig.key(language: "ja")] { #expect(try await rig.open(at: 5, key: key).count == 12) }
        #expect(await rig.lists.list(for: rig.key, now: .now + 8 * 24 * 60 * 60) == nil)
        #expect(try await rig.open(at: 5).count == 12, "An expired list is deleted")
    }

    @Test("A page that isn't here waits for the source and is asked for at today's address")
    func waitsForTodaysAddress() async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2], today: pages(10, folder: "today"))
        defer { rig.end() }
        await rig.site.hold()
        _ = try await rig.open(at: 1)
        let held = await rig.cache.address(of: address(2), context: nil)
        #expect(held.url == address(2), "A picture that is here comes from where it is kept")
        let waiting = Task { await rig.cache.address(of: address(7), context: nil).url }
        let givenUp = Task { await rig.cache.address(of: address(8), context: nil).url }
        try await Task.sleep(for: .milliseconds(50))
        givenUp.cancel()
        #expect(await givenUp.value == address(8), "Let go before the source has answered")
        await rig.site.release()
        #expect(await waiting.value == address(7, folder: "today"))
        #expect(await rig.cache.address(of: address(3), context: nil).url == address(3, folder: "today"))
        let foreign = URL(string: "https://example.invalid/cover.jpg")!
        #expect(await rig.cache.address(of: foreign, context: ["a": "b"]).url == foreign)
    }

    @Test("Offline, the pages here still open, and the list is kept for the next time")
    func offline() async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2], failure: URLError(.notConnectedToInternet))
        defer { rig.end() }
        #expect(try await rig.open(at: 1).count == 10)
        #expect(await rig.cache.address(of: address(7), context: nil).url == address(7))
        #expect(await rig.lists.list(for: rig.key) == pages(10))
        let worded = try await Rig(kept: pages(10), held: [1, 2], failure: SourceError.message("Unable to resolve host"), isOffline: true)
        defer { worded.end() }
        _ = try await worded.open(at: 1)
        _ = await worded.cache.address(of: address(7), context: nil)
        #expect(await worded.lists.list(for: worded.key) != nil)
    }

    @Test("A source in trouble says nothing about the chapter: the book opens from here again", arguments: [
        SourceError.message("error.unknown"), .message("Internal Server Error"), .message("HTTP error 503"), .unavailable
    ])
    func busySource(failure: SourceError) async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2], failure: failure)
        defer { rig.end() }
        _ = try await rig.open(at: 1)
        _ = await rig.cache.address(of: address(7), context: nil)
        #expect(rig.cache.standing(of: rig.key) == nil, "Nobody can say it ends elsewhere")
        #expect(try await rig.read() == pages(10))
        #expect(await rig.lists.list(for: rig.key) == pages(10))
        #expect(HonbakoChapterAvailability.shared.state(for: rig.key) == .available)
        #expect(try await rig.open(at: 1, now: .now + 120) == pages(10))
    }

    @Test("A reload the source doesn't answer throws away neither the list nor what is known of it", arguments: [
        URLError(.notConnectedToInternet) as any Error, SourceError.message("HTTP error 503")
    ])
    func reloadWithoutAnswer(failure: any Error) async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2], today: pages(12, folder: "today"))
        defer { rig.end() }
        _ = try await rig.open(at: 1)
        #expect(await rig.cache.address(of: address(7), context: nil).url == address(7, folder: "today"))
        try await wait { await rig.lists.list(for: rig.key) == pages(12, folder: "today") }
        await rig.site.fail(with: failure)
        await #expect(throws: (any Error).self) { try await rig.read(refreshing: true) }
        #expect(await rig.site.asked == 2, "It was really asked")
        #expect(await rig.lists.list(for: rig.key) == pages(12, folder: "today"))
        #expect(try await rig.read() == pages(12, folder: "today"))
        #expect(await rig.site.asked == 2)
        #expect(await rig.cache.address(of: address(8), context: nil).url == address(8, folder: "today"), "The pages shown are still found")
        guard case .changed? = rig.cache.standing(of: rig.key) else { Issue.record("Its end is still elsewhere"); return }
    }

    @Test("A reload cut short leaves nobody waiting for an answer that won't come")
    func reloadWhileAsking() async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2], failure: URLError(.timedOut))
        defer { rig.end() }
        await rig.site.hold()
        _ = try await rig.open(at: 1)
        let reload = Task { try await rig.read(refreshing: true) }
        try await wait { await rig.site.asked == 2 }
        await rig.site.release()
        await #expect(throws: URLError.self) { try await reload.value }
        #expect(rig.cache.standing(of: rig.key) == nil)
        #expect(await rig.cache.address(of: address(7), context: nil).url == address(7))
        #expect(await rig.lists.list(for: rig.key) == pages(10))
    }

    @Test("A reload the source refuses, or answers with no pages, drops the list", arguments: [true, false])
    func reloadRefused(throwing: Bool) async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2])
        defer { rig.end() }
        _ = try await rig.open(at: 1)
        _ = await rig.cache.address(of: address(7), context: nil)
        await rig.site.fail(with: throwing ? SourceError.message("HTTP error 404") : nil)
        if throwing { await #expect(throws: SourceError.self) { try await rig.read(refreshing: true) } }
        else { #expect(try await rig.read(refreshing: true).isEmpty) }
        try await wait { await rig.lists.list(for: rig.key) == nil }
        #expect(HonbakoChapterAvailability.shared.state(for: rig.key) != .available)
    }

    @Test("A chapter its source has locked or taken away opens from here no more")
    func removed() async throws {
        let locked = try await Rig(kept: pages(10), held: [1, 2], failure: SourceError.message("Locked"))
        defer { locked.end() }
        _ = try await locked.open(at: 1)
        _ = await locked.cache.address(of: address(7), context: nil)
        #expect(await locked.lists.list(for: locked.key) == nil)
        await #expect(throws: SourceError.self) { try await locked.read() }

        let gone = try await Rig(kept: pages(10), held: [1, 2], today: [])
        defer { gone.end() }
        _ = try await gone.open(at: 1)
        _ = await gone.cache.address(of: address(7), context: nil)
        #expect(await gone.lists.list(for: gone.key) == nil)
        try await wait { HonbakoChapterAvailability.shared.state(for: gone.key) == .unavailable }
    }

    @Test("A chapter with another number of pages is announced together with them")
    func changedCount() async throws {
        let rig = try await Rig(kept: pages(10), held: [1, 2], today: pages(12))
        defer { rig.end() }
        let changes = OSAllocatedUnfairLock(initialState: [HonbakoPageListChange]())
        let key = rig.key
        let observer = NotificationCenter.default.addObserver(forName: HonbakoPageListChange.notification, object: nil, queue: nil) { note in
            guard let change = note.object as? HonbakoPageListChange, change.key == key else { return }
            changes.withLock { $0.append(change) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        _ = try await rig.open(at: 1)
        try await wait { !changes.withLock { $0.isEmpty } }
        let change = try #require(changes.withLock { $0.first })
        #expect(change.keepsPlace(1) && change.keepsPlace(10))
        #expect(change.listed == pages(12), "An open book has nothing left to ask for")
        #expect(try await rig.read() == pages(12))
        #expect(await rig.site.asked == 1)
        #expect(try await rig.read(refreshing: true) == pages(12))
        #expect(await rig.site.asked == 2, "A reload the reader asks for is a real one")
    }

    @Test("Until the source has answered nobody knows whether the last page shown is the chapter's last")
    func standing() async throws {
        for (today, endIsShown) in [(pages(10), true), (pages(12), false), (pages(8), true), (pages(12, folder: "new"), false)] {
            let rig = try await Rig(kept: pages(10), held: [9, 10], today: today)
            defer { rig.end() }
            await rig.site.hold()
            _ = try await rig.open(at: 10)
            guard case .asking(let answer)? = rig.cache.standing(of: rig.key) else { Issue.record("It isn't known yet"); return }
            await rig.site.release()
            #expect(await answer.value.endIsShown == endIsShown)
            switch rig.cache.standing(of: rig.key) {
            case nil: #expect(today.count == 10)
            case .changed(let change)?: #expect(change.listed == today && change.endIsShown == endIsShown)
            case .asking?: Issue.record("It has answered")
            }
        }
        let offline = try await Rig(kept: pages(10), held: [9, 10], failure: URLError(.notConnectedToInternet))
        defer { offline.end() }
        await offline.site.hold()
        _ = try await offline.open(at: 10)
        guard case .asking(let answer)? = offline.cache.standing(of: offline.key) else { Issue.record("It isn't known yet"); return }
        await offline.site.release()
        #expect(await answer.value.endIsShown)
        #expect(offline.cache.standing(of: offline.key) == nil)
        let again = try await Rig(kept: pages(10), held: [9, 10])
        defer { again.end() }
        await again.site.hold()
        _ = try await again.open(at: 10)
        guard case .asking(let first)? = again.cache.standing(of: again.key) else { Issue.record("It isn't known yet"); return }
        await again.cache.invalidate(again.key)
        await again.site.release()
        #expect(await !first.value.endIsShown)
        #expect(again.cache.standing(of: again.key) == nil)
    }

    @Test("What a slow source says is good for a minute from when it says it")
    func slowAnswer() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for kept in [pages(10), nil] {
            let rig = try await Rig(kept: nil, held: [1, 2], today: pages(12))
            defer { rig.end() }
            if let kept { await rig.lists.keep(kept, for: rig.key, now: now) }
            await rig.site.hold()
            let opening = Task { try await rig.open(at: 1, now: now) }
            try await wait { await rig.site.asked == 1 }
            try await Task.sleep(for: .milliseconds(400))
            await rig.site.release()
            _ = try await opening.value
            _ = await rig.cache.address(of: address(7), context: nil)
            #expect(try await rig.read(now: now + 60.2) == pages(12))
            #expect(await rig.site.asked == 1)
        }
    }

    @Test("A page keeps its place only when all up to it, and the page beside it, are the same")
    func place() throws {
        let marker = NSObject()
        let key = HonbakoChapterPageListCache.Key(sourceInstance: ObjectIdentifier(marker), sourceKey: "s", mangaKey: "m", chapterKey: "c", language: "")
        var moved = pages(12)
        moved[4] = pages(1, folder: "new")[0]
        let change = HonbakoPageListChange(key: key, shown: pages(10), listed: moved)
        #expect(change.keepsPlace(3))
        #expect(!change.keepsPlace(4) && !change.keepsPlace(5) && !change.keepsPlace(9))
        #expect(!change.keepsPlace(0) && !change.keepsPlace(11))
        #expect(!HonbakoPageListChange(key: key, shown: pages(10), listed: pages(3)).keepsPlace(5))
    }

    @Test("A list is kept as it is read, but not in private reading")
    func keepsWhatIsRead() async throws {
        let rig = try await Rig(kept: nil, held: [], today: pages(8))
        defer { rig.end() }
        #expect(try await rig.read().count == 8)
        try await wait { await rig.lists.list(for: rig.key) == pages(8) }
        await rig.cache.invalidate(rig.key)
        #expect(await rig.lists.list(for: rig.key) == nil, "Trying again never starts from the old list")

        let letGo = try await Rig(kept: pages(10), held: [1, 2])
        defer { letGo.end() }
        await letGo.site.hold()
        _ = try await letGo.open(at: 1)
        await letGo.cache.invalidate(letGo.key, keepsList: true)
        #expect(try await letGo.open(at: 1).count == 10, "A book closed while it opened starts from its list again")
        await letGo.site.release()

        let secret = try await Rig(kept: nil, held: [], today: pages(8), mayKeep: false)
        defer { secret.end() }
        _ = try await secret.read()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await secret.lists.list(for: secret.key) == nil)
    }

    @Test("Addresses that expire or hold a key are never kept")
    func privateAddresses() {
        func keeps(_ address: String, _ context: PageContext? = nil) -> Bool {
            HonbakoKeptPageLists.isKeepable([.init(.at(URL(string: address)!, context))])
        }
        #expect(keeps("https://img.example.com/a/1.jpg"))
        #expect(keeps("https://img.example.com/a/1.jpg?v=3&w=800"))
        #expect(keeps("http://server.local:25600/api/v1/books/1/pages/1?convert=png"), "A Komga page: its password goes in a header")
        #expect(!keeps("https://server.local/api/Reader/image?chapterId=1&page=0&apiKey=secret"), "A Kavita page")
        #expect(!keeps("https://img.example.com/1.jpg?token=abc"))
        #expect(!keeps("https://img.example.com/1.jpg?X-Amz-Expires=300&X-Amz-Signature=abc"))
        #expect(!keeps("https://img.example.com/1.jpg?v=0123456789abcdef0123456789"))
        #expect(!keeps("https://user:password@img.example.com/1.jpg"))
        #expect(!keeps("https://img.example.com/eyJhbGciOiJIUzI1NiJ9.e30.x/1.jpg"))
        #expect(!keeps("file:///tmp/1.jpg"))
        #expect(!keeps("https://img.example.com/1.jpg", ["Cookie": "session=1"]), "What isn't known may be private")
        #expect(!HonbakoKeptPageLists.isKeepable([.init(.written("A page of a novel"))]))
        #expect(!HonbakoKeptPageLists.isKeepable([]))
    }

    #if HONBAKO_JAVA_EXTENSIONS
    @Test("An extension's page is kept only with the picture's own address")
    func extensionPages() {
        let url = URL(string: "https://img.example.com/1.jpg")!
        func keeps(_ page: String, _ image: String) -> Bool {
            HonbakoKeptPageLists.isKeepable([.init(.at(url, ["java.page": page, "java.index": "0", "java.image": image]))])
        }
        #expect(keeps("", url.absoluteString))
        #expect(keeps("https://example.com/chapter/1", url.absoluteString))
        #expect(!keeps("https://example.com/chapter/1", ""), "Its picture is found only by asking the extension")
        #expect(!keeps("https://example.com/chapter/1?session=abc", url.absoluteString))
    }
    #endif

    @Test("A source that gives a chapter new addresses each time is left out altogether")
    func changingAddresses() async throws {
        let rig = try await Rig(kept: pages(5), held: [])
        defer { rig.end() }
        let other = rig.key(chapter: "other")
        await rig.lists.keep(pages(3, folder: "other"), for: other)
        await rig.lists.keep(pages(5, folder: "signed-2"), for: rig.key)
        #expect(await rig.lists.list(for: rig.key) == nil)
        #expect(await rig.lists.list(for: other) == nil)
        await rig.lists.keep(pages(3, folder: "other"), for: other)
        #expect(await rig.lists.list(for: other) == nil)
        await rig.lists.keep(pages(3, folder: "other"), for: other, now: .now + 8 * 24 * 60 * 60)
        #expect(await rig.lists.list(for: other, now: .now + 8 * 24 * 60 * 60) != nil, "It is given another chance in a week")
    }

    @Test("The lists read longest ago go first, and a removed source takes its lists along")
    func bounded() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-lists-\(UUID().uuidString)", isDirectory: true)
        defer { folder.erase() }
        let marker = NSObject()
        func key(_ source: String, _ chapter: String) -> HonbakoChapterPageListCache.Key {
            .init(sourceInstance: ObjectIdentifier(marker), sourceKey: source, mangaKey: "m", chapterKey: chapter, language: "en")
        }
        let lists = HonbakoKeptPageLists(directory: folder, limit: 2)
        for chapter in ["1", "2", "3"] {
            await lists.keep(pages(2), for: key("a", chapter))
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await lists.list(for: key("a", "1")) == nil)
        #expect(await lists.list(for: key("a", "3")) == pages(2))
        await lists.keep(pages(2), for: key("b", "1"))
        await lists.forget(sourceKey: "a")
        #expect(await lists.list(for: key("a", "3")) == nil)
        #expect(await lists.list(for: key("b", "1")) != nil)
    }

    #if HONBAKO_JAVA_EXTENSIONS
    @Test("What is past its time goes without its chapter being opened, a source's headers with its last list")
    func dropsOld() async throws {
        let rig = try await Rig(kept: pages(3), held: [])
        defer { rig.end() }
        let old = rig.key(chapter: "old")
        await rig.lists.keep(pages(3), for: old)
        var gone = JavaExtensionPageHeaders(file: headersFile("gone", in: rig.folder))
        gone.keep(["User-Agent": "App"], for: "img.example.com")
        var read = JavaExtensionPageHeaders(file: headersFile(rig.sourceKey, in: rig.folder))
        read.keep(["User-Agent": "App"], for: "img.example.com")
        await rig.lists.dropOld()
        #expect(rig.folder.files.count == 4, "Nothing is old yet")
        let others = Set(rig.folder.files.map(\.lastPathComponent))
        await rig.lists.remove(rig.key)
        let recent = try #require(others.subtracting(rig.folder.files.map(\.lastPathComponent)).first)
        await rig.lists.keep(pages(3), for: rig.key)
        for file in rig.folder.files where file.lastPathComponent != recent {
            try FileManager.default.setAttributes([.modificationDate: Date.now - 8 * 24 * 60 * 60], ofItemAtPath: file.path)
        }
        await rig.lists.dropOld()
        #expect(await rig.lists.list(for: rig.key) != nil)
        #expect(await rig.lists.list(for: old) == nil)
        #expect(headersFile(rig.sourceKey, in: rig.folder).exists, "Its source still has a list")
        #expect(!headersFile("gone", in: rig.folder).exists)
        await rig.lists.dropOld(now: .now + 8 * 24 * 60 * 60)
        #expect(rig.folder.files.isEmpty)
    }

    private func headersFile(_ source: String, in folder: URL) -> URL {
        folder.appendingPathComponent(HonbakoKeptPageLists.headersFile(sourceKey: source, version: "1").lastPathComponent)
    }

    @Test("Only headers that name the app and the page are kept with a host")
    func headers() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("headers-\(UUID().uuidString).headers")
        defer { file.erase() }
        let plain = ["User-Agent": "App", "Referer": "https://example.com/"]
        var kept = JavaExtensionPageHeaders(file: file)
        kept.keep(plain, for: "img.example.com")
        kept.keep(["Referer": "https://example.com/", "Cookie": "session=1"], for: "private.example.com")
        kept.keep(["Referer": "https://example.com/read?token=abc"], for: "signed.example.com")
        func read(_ host: String) -> [String: String]? {
            var headers = JavaExtensionPageHeaders(file: file)
            return headers.headers(for: host)
        }
        #expect(read("img.example.com") == plain)
        #expect(read("private.example.com") == nil)
        #expect(read("signed.example.com") == nil)
        kept.keep(["Cookie": "session=1"], for: "img.example.com")
        #expect(read("img.example.com") == nil, "A host that starts sending a cookie is dropped")
    }
    #endif

    @MainActor private final class Rig {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-lists-\(UUID().uuidString)", isDirectory: true)
        let marker = NSObject()
        let sourceKey = "kept-\(UUID().uuidString)"
        let lists: HonbakoKeptPageLists
        let cache: HonbakoChapterPageListCache
        let site: Site
        var key: HonbakoChapterPageListCache.Key { key() }

        init(kept: [HonbakoKit.Page]?, held: [Int], today: [HonbakoKit.Page]? = nil, failure: Error? = nil,
             mayKeep: Bool = true, isOffline: Bool = false) async throws {
            lists = HonbakoKeptPageLists(directory: folder)
            site = Site(pages: today ?? kept ?? [], failure: failure)
            let onDevice = Set(held.map { HonbakoKeptPageListsTests.address($0) })
            cache = HonbakoChapterPageListCache(kept: lists, holdsPicture: { onDevice.contains($0) }, mayKeep: { mayKeep },
                                                isOffline: { isOffline })
            if let kept { await lists.keep(kept, for: key) }
        }

        func key(version: Int = 1, chapter: String = "chapter", language: String = "en") -> HonbakoChapterPageListCache.Key {
            .init(sourceInstance: ObjectIdentifier(marker), sourceKey: sourceKey, sourceVersion: version, mangaKey: "book",
                  chapterKey: chapter, language: language)
        }

        func open(at landing: Int, length: Int = 0, key: HonbakoChapterPageListCache.Key? = nil, now: Date = .now) async throws -> [HonbakoKit.Page] {
            let site = site
            return try await cache.pages(for: key ?? self.key, landing: landing, length: length, now: now) { try await site.list() }
        }

        func read(refreshing: Bool = false, now: Date = .now) async throws -> [HonbakoKit.Page] {
            let site = site
            return try await cache.pages(for: key, forceRefresh: refreshing, now: now) { try await site.list() }
        }

        func end() {
            folder.erase()
            HonbakoChapterAvailability.shared.clear(sourceKey: sourceKey)
        }
    }

    private actor Site {
        private(set) var asked = 0
        private var pages: [HonbakoKit.Page]
        private var failure: Error?
        private var isHeld = false
        private var held: [CheckedContinuation<Void, Never>] = []

        init(pages: [HonbakoKit.Page], failure: Error?) { self.pages = pages; self.failure = failure }
        func fail(with error: Error?) {
            failure = error
            pages = []
        }
        func hold() { isHeld = true }
        func release() {
            isHeld = false
            held.forEach { $0.resume() }
            held = []
        }
        func list() async throws -> [HonbakoKit.Page] {
            asked += 1
            if isHeld { await withCheckedContinuation { held.append($0) } }
            if let failure { throw failure }
            return pages
        }
    }

    nonisolated private static func address(_ number: Int, folder: String = "chapter") -> URL {
        URL(string: "https://example.invalid/\(folder)/\(number).jpg")!
    }
    private func address(_ number: Int, folder: String = "chapter") -> URL { Self.address(number, folder: folder) }
    private func pages(_ count: Int, folder: String = "chapter") -> [HonbakoKit.Page] {
        (0..<count).map { .init(.at(address($0 + 1, folder: folder))) }
    }

    private func wait(_ predicate: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(await predicate()), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(await predicate())
    }
}
