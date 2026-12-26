#if HONBAKO_APP
import CryptoKit
import Foundation
import HonbakoKit

actor JavaExtensionNotes {
    static let shared = JavaExtensionNotes()
    static let limit = 1000

    struct Book: Codable, Equatable {
        var manga: String?
        var chapters: [String: String] = [:]
        var isEmpty: Bool { manga == nil && chapters.isEmpty }
    }

    private struct Key: Hashable { let source, manga: String }

    private let directory: URL
    private let limit: Int
    private let mayWrite: @Sendable () -> Bool
    private var recent: [(key: Key, book: Book)] = []
    private var seen: Set<Key> = []
    private var listed = HonbakoTimedCache<String>(lifetime: 24 * 60 * 60, capacity: 500)

    init(directory: URL = JavaExtensionLibrary.directory.appending(path: "Notes", directoryHint: .isDirectory),
         limit: Int = JavaExtensionNotes.limit,
         mayWrite: @escaping @Sendable () -> Bool = { !Choices.readsInPrivate.value }) {
        self.directory = directory
        self.limit = max(1, limit)
        self.mayWrite = mayWrite
    }

    func note(onManga manga: String, from source: String) -> String? {
        let key = Key(source: source, manga: manga)
        return listed.value(for: Self.name(key)) ?? book(key).manga
    }

    func note(onChapter chapter: String, of manga: String, from source: String) -> String? {
        book(.init(source: source, manga: manga)).chapters[chapter]
    }

    func knowsChapters(of manga: String, from source: String) -> Bool {
        seen.contains(.init(source: source, manga: manga))
    }

    func list(_ entries: [JavaBridge.Manga], from source: String) {
        for entry in entries {
            guard let memo = entry.memo else { continue }
            listed.store(memo, for: Self.name(.init(source: source, manga: entry.url)))
        }
    }

    func keep(manga note: String?, chapters: [JavaBridge.Chapter]?, of manga: String, from source: String) {
        let key = Key(source: source, manga: manga), last = book(key)
        var book = last
        if let note = note ?? listed.value(for: Self.name(key)) { book.manga = note }
        if let note { listed.store(note, for: Self.name(key)) }
        if let chapters, !chapters.isEmpty {
            book.chapters = Dictionary(chapters.compactMap { chapter in chapter.memo.map { (chapter.url, $0) } }, uniquingKeysWith: { $1 })
            seen.insert(key)
        }
        remember(book, for: key)
        guard mayWrite() else { return }
        let file = file(for: key)
        guard !book.isEmpty else { return file.erase() }
        let isNew = !file.exists
        guard isNew || book != last else {
            try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
            return
        }
        guard let data = try? JSONEncoder().encode(book) else { return }
        directory.makeFolder()
        try? data.write(to: file, options: .atomic)
        if isNew { directory.filesNewestFirst.dropFirst(limit).forEach { $0.erase() } }
    }

    nonisolated func pages<Pages: Sendable>(
        ofChapter chapter: String, of manga: String, from source: String,
        ask: @Sendable (_ note: String?) async throws -> Pages, askForChapters: @Sendable () async throws -> Void
    ) async throws -> Pages {
        let note = await note(onChapter: chapter, of: manga, from: source)
        do {
            return try await ask(note)
        } catch SourceError.message(let text) where note == nil && !JavaExtensionRuntime.isOwnMessage(text) {
            guard await !knowsChapters(of: manga, from: source) else { throw SourceError.message(text) }
            try Task.checkCancellation()
            try? await askForChapters()
            try Task.checkCancellation()
            guard let note = await self.note(onChapter: chapter, of: manga, from: source) else { throw SourceError.message(text) }
            return try await ask(note)
        }
    }

    private func book(_ key: Key) -> Book {
        if let kept = recent.first(where: { $0.key == key }) { return kept.book }
        let book = (try? Data(contentsOf: file(for: key))).flatMap { try? JSONDecoder().decode(Book.self, from: $0) } ?? .init()
        remember(book, for: key)
        return book
    }

    private func remember(_ book: Book, for key: Key) {
        recent.removeAll { $0.key == key }
        recent.append((key, book))
        if recent.count > 8 { recent.removeFirst() }
    }

    private func file(for key: Key) -> URL { directory.appending(path: Self.name(key) + ".json") }

    private static func name(_ key: Key) -> String {
        SHA256.hash(data: Data("\(key.source)\u{1F}\(key.manga)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
