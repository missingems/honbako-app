@testable import Honbako
import Foundation
import Testing

@Suite struct HonbakoOwnFilesTests {
    private func change(saved: [String: [String: String]], found: [String: [String]], here: Set<String>) -> FolderChange {
        FolderChange(saved: saved, found: found, here: here)
    }

    @Test("A file that was here and is gone loses its chapter, and a new one is new")
    func filesInAFolder() {
        let change = change(saved: ["Harbor": ["a": "1.cbz", "b": "2.cbz"]], found: ["Harbor": ["2.cbz", "3.cbz"]],
                            here: ["Harbor/", "Harbor/1.cbz", "Harbor/2.cbz"])
        #expect(change.seriesGone.isEmpty)
        #expect(change.chaptersGone == ["Harbor": ["a"]])
        #expect(!change.isNew("2.cbz", in: "Harbor") && change.isNew("3.cbz", in: "Harbor"))
        #expect(change.here == ["Harbor/", "Harbor/2.cbz", "Harbor/3.cbz"])
    }

    @Test("A series goes with its folder only when all of it was here")
    func folderGone() {
        let saved = ["Harbor": ["a": "1.cbz", "b": "2.cbz"]]
        let all = change(saved: saved, found: [:], here: ["Harbor/1.cbz", "Harbor/2.cbz"])
        #expect(all.seriesGone == ["Harbor"] && all.chaptersGone.isEmpty)
        let some = change(saved: saved, found: [:], here: ["Harbor/1.cbz"])
        #expect(some.seriesGone.isEmpty && some.chaptersGone == ["Harbor": ["a"]])
        let none = change(saved: saved, found: [:], here: [])
        #expect(none.seriesGone.isEmpty && none.chaptersGone.isEmpty)
    }

    @Test("A series with nothing in it goes only if its folder was here")
    func emptySeries() {
        #expect(change(saved: ["Harbor": [:]], found: [:], here: ["Harbor/"]).seriesGone == ["Harbor"])
        #expect(change(saved: ["Harbor": [:]], found: [:], here: ["Harbor 2/"]).seriesGone.isEmpty)
        #expect(change(saved: ["Harbor": [:]], found: ["Harbor": []], here: ["Harbor/"]).seriesGone.isEmpty)
    }

    @Test("The same name written another way on the disk is the same file")
    func spelling() {
        let change = change(saved: ["Harbor": ["a": "Cafe\u{301}.cbz"]], found: ["Harbor": ["Caf\u{E9}.cbz"]], here: ["Harbor/Caf\u{E9}.cbz"])
        #expect(!change.isNew("Cafe\u{301}.cbz", in: "Harbor") && change.chaptersGone.isEmpty)
    }

    @Test("The watch tells of a file, of the folder going, and of files in the folder that takes its place", .timeLimit(.minutes(1)))
    func watch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)", isDirectory: true)
        defer { folder.erase() }
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let watch = FolderWatch(folder) { change.yield() }
        var next = changes.makeAsyncIterator()
        while !folder.exists { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        try Data("1".utf8).write(to: folder.appendingPathComponent("1.cbz"))
        await next.next()
        folder.erase()
        await next.next()
        while !folder.exists { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        try Data("2".utf8).write(to: folder.appendingPathComponent("2.cbz"))
        await next.next()
        #expect(folder.appendingPathComponent("2.cbz").exists)
        withExtendedLifetime(watch) {}
    }
}
