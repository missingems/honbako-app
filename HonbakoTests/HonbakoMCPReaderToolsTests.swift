@testable import Honbako
import Foundation
import HonbakoKit
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoMCPReaderToolsTests {
    private typealias J = HonbakoAutomationJSON
    private typealias Tools = HonbakoMCPReaderTools

    private func store(_ permissions: [String: Bool]) -> HonbakoLocalMCPStore {
        let store = HonbakoLocalMCPStore(deviceId: UUID().uuidString.lowercased(), deviceName: "Test", jobsFile: nil)
        store.permissions = { permissions }
        return store
    }
    private let everything = ["libraryRead": true, "readingRead": true, "readingWrite": true]

    private func fields(_ value: J) throws -> [String: J] {
        guard case .object(let fields) = value else { Issue.record("Expected an object"); throw CancellationError() }
        return fields
    }
    private func items(_ value: J?) -> [J] { if case .array(let items)? = value { items } else { [] } }
    private func code(_ work: () async throws -> some Any) async -> String? {
        do { _ = try await work(); return nil } catch { return (error as? HonbakoLocalMCPStore.Failure)?.code ?? "\(error)" }
    }

    @Test("Every tool is offered once, with a schema, and is answered")
    func offered() throws {
        let all = items(HonbakoLocalMCPProtocol.definitions.tools)
        let names = try all.map { try #require(try fields($0)["name"]?.string) }
        #expect(Set(names).count == names.count)
        #expect(Tools.reading.union(Tools.changing).isSubset(of: names))
        #expect(names.count > Tools.reading.count + Tools.changing.count)
        for tool in all where Tools.handles(try #require(try fields(tool)["name"]?.string)) {
            let tool = try fields(tool), schema = try fields(try #require(tool["inputSchema"]))
            let properties = try fields(try #require(schema["properties"]))
            #expect(items(schema["required"]).allSatisfy { properties[$0.string ?? ""] != nil })
            #expect(try fields(try #require(tool["annotations"]))["readOnlyHint"] == .bool(Tools.reading.contains(tool["name"]!.string!)))
        }
        #expect(HonbakoLocalMCPProtocol.definitions.instructions.contains("honbako_get_book"))
    }

    @Test("Nothing changes until its own switch is on, whoever connected before", arguments: Tools.changing.sorted())
    func needsTheSwitch(_ tool: String) async {
        let before = store(["libraryRead": true, "readingRead": true, "libraryWrite": true, "sourcesWrite": true])
        #expect(await code { try await before.call(tool, [:]) } == "permission_disabled")
    }

    @Test("Looking needs the library switch", arguments: Tools.reading.sorted())
    func looking(_ tool: String) async {
        let closed = store(["libraryRead": false, "readingWrite": true])
        #expect(await code { try await closed.call(tool, [:]) } == "permission_disabled")
    }

    @Test("A connection from before this switch doesn't get it")
    func earlierConnection() {
        let defaults = UserDefaults(suiteName: "HonbakoMCPReaderToolsTests-\(UUID().uuidString)")!
        defaults.set(true, forKey: "Honbako.LocalMCP.Enabled")
        HonbakoAutomationService.keepEarlierChoices(in: defaults)
        #expect(HonbakoAutomationService.allows("LibraryChanges", in: defaults))
        #expect(!HonbakoAutomationService.allows(HonbakoAutomationService.organizingKey, in: defaults))
        HonbakoAutomationService.store(["readingWrite": true], in: defaults)
        #expect(HonbakoAutomationService.allows(HonbakoAutomationService.organizingKey, in: defaults))
        #expect(HonbakoAutomationService.shared.permissions["readingWrite"] == nil, "The server knows six switches")
    }

    @Test("A book is looked at, marked and tagged", .sharedStore)
    func wholeBook() async throws {
        let scope = try SharedStoreScope(), id = scope.series("s")
        defer { scope.cleanUp() }
        let secret = "https://books.example/2?token=abc"
        scope.write { context in
            context.book(id).shelve(.init(sourceKey: id.sourceKey, key: id.mangaKey, title: "A Book", authors: ["Someone"]), with: [
                .init(key: "1", chapterNumber: 1), .init(key: secret, chapterNumber: 2), .init(key: "3", chapterNumber: 3, locked: true)
            ])
        }
        let mcp = store(everything)
        let book: [String: J] = ["sourceId": .string(id.sourceKey), "mangaId": .string(id.mangaKey)]
        func chapters(_ mcp: HonbakoLocalMCPStore) async throws -> [[String: J]] {
            try items(try fields(try await mcp.call("honbako_get_book", book))["chapters"]).map(fields)
        }
        func chapter(_ number: Double) async throws -> [String: J] {
            try #require(try await chapters(mcp).first { $0["chapter"] == .number(number) })
        }

        let first = try fields(try await mcp.call("honbako_get_book", book))
        #expect(first["title"] == .string("A Book"))
        #expect(first["inLibrary"] == .bool(true))
        #expect(first["chapterCount"] == .number(3))
        let hidden = try #require(try await chapter(2)["chapterId"]?.string)
        #expect(hidden.hasPrefix("chapter-"), "An address with a sign-in in it stays here")
        #expect(!"\(first)".contains("token=abc"))

        let part = try fields(try await mcp.call("honbako_get_book", book.merging(["limit": .number(2)]) { $1 }))
        #expect(items(part["chapters"]).count == 2)
        #expect(part["nextOffset"] == .number(2))

        let both: J = .array([.string("1"), .string(hidden)])
        _ = try await mcp.call("honbako_mark_chapters", book.merging(["chapterIds": both, "read": .bool(true)]) { $1 })
        #expect(try await chapter(1)["read"] == .bool(true))
        #expect(try await chapter(2)["read"] == .bool(true))
        #expect(try await chapter(3)["read"] == .bool(false))
        _ = try await mcp.call("honbako_mark_chapters", book.merging(["chapterIds": .array([.string("1")]), "read": .bool(false)]) { $1 })
        #expect(try await chapter(1)["read"] == .bool(false))
        #expect(try await chapter(2)["read"] == .bool(true))

        let quiet = try await chapters(store(["libraryRead": true, "readingRead": false]))
        #expect(quiet.allSatisfy { $0["read"] == nil && $0["page"] == nil }, "Progress has a switch of its own")

        let tag = scope.categoryTitle("Tag")
        let tagged = try fields(try await mcp.call("honbako_set_tags", book.merging(["add": .array([.string(tag)])]) { $1 }))
        #expect(tagged["tags"] == .array([.string(tag)]))
        let untagged = try fields(try await mcp.call("honbako_set_tags", book.merging(["remove": .array([.string(tag)])]) { $1 }))
        #expect(untagged["tags"] == .array([]))

        #expect(await code { try await mcp.call("honbako_mark_chapters", book.merging(["chapterIds": .array([.string("9")]), "read": .bool(true)]) { $1 }) } == "chapter_not_found")
        #expect(await code { try await mcp.call("honbako_open_book", book.merging(["chapterId": .string("3")]) { $1 }) } == "chapter_locked")
        #expect(await code { try await mcp.call("honbako_get_book", book.merging(["extra": .bool(true)]) { $1 }) } == "invalid_request")
        let elsewhere = book.merging(["mangaId": .string("other"), "chapterIds": .array([.string("1")]), "read": .bool(true)]) { $1 }
        #expect(await code { try await mcp.call("honbako_mark_chapters", elsewhere) } == "not_in_library")
        if !HonbakoProStore.shared.hasPro {
            let asked = book.merging(["chapterIds": .array([.string("1")]), "action": .string("download")]) { $1 }
            #expect(await code { try await mcp.call("honbako_manage_downloads", asked) } == "pro_needed")
        }
        let removed = try fields(try await mcp.call("honbako_manage_downloads", book.merging(["chapterIds": .array([.string("1")]), "action": .string("remove")]) { $1 }))
        #expect(removed["removed"] == .number(1))
        let own: [String: J] = ["sourceId": .string(FilesSource.key), "mangaId": .string("x"), "chapterIds": .array([.string("1")]), "action": .string("remove")]
        #expect(await code { try await mcp.call("honbako_manage_downloads", own) } == "own_file")
        #expect(await code { try await mcp.call("honbako_browse_source", ["sourceId": .string("nowhere")]) } == "source_not_connected")
    }

    @Test("A connected source is browsed, page by page", .sharedStore)
    func browsing() async throws {
        let server = ContractServer("komga") { request in
            request.path == "/komga/api/v1/series/list" ? .fixture("komga-series-page") : .json("[]")
        }
        defer { server.close() }
        let key = try #require(await SourceList.shared.add(.komga, named: "AI \(UUID().uuidString.prefix(6))", at: URL(string: server.origin + "/komga")!, user: "reader", password: "placeholder"))
        let mcp = store(everything)
        let answer: J?
        do { answer = try await mcp.call("honbako_browse_source", ["sourceId": .string(key)]) } catch { answer = nil; Issue.record(error) }
        await SourceList.shared.remove(key)
        let reply = try fields(try #require(answer)), books = items(reply["books"])
        #expect(try books.map { try fields($0)["title"]?.string } == ["Finished Story", "Dropped Comic", ""])
        for book in books {
            let book = try fields(book)
            #expect(book["sourceId"] == .string(key) && book["inLibrary"] == .bool(false))
            #expect(book["mangaId"]?.string?.isEmpty == false)
        }
        #expect(await code { try await mcp.call("honbako_browse_source", ["sourceId": .string(key)]) } == "source_not_connected")
    }

    @Test("An answer is as new as the question, not as the last poll")
    func freshAnswers() async throws {
        let mcp = store(everything)
        var titles = ["One"]
        mcp.current = {
            .init(generatedAt: Date.now.ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true)),
                  library: titles.map { .init(sourceId: "owned", mangaId: $0, title: $0) }, sources: [], reading: nil)
        }
        func found() async throws -> Int { items(try fields(try await mcp.call("honbako_search_library", ["query": .string("")]))["matches"]).count }
        #expect(try await found() == 1)
        titles.append("Two")
        #expect(try await found() == 2)
    }

    @Test("The page about your data renders")
    func dataPage() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: NavigationStack { HonbakoYourDataView() })
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<5 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(100)) }
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try picture.pngData()?.write(to: URL.temporaryDirectory.appending(path: "your-data.png"))
        #expect(picture.size == window.bounds.size)
    }
}
