import Foundation
import HonbakoKit

struct OfflineShelf: Sendable {
    static let device = OfflineShelf(root: URL.documentsDirectory.appending(path: "Downloads", directoryHint: .isDirectory))

    let root: URL

    var desks: URL { root.appendingPathComponent(".saving", isDirectory: true) }

    static let unfinishedMark = ".tmp_"

    func place(ofSource key: String) -> URL { root.child(named: key) }

    func place(of book: MangaIdentifier) -> URL {
        place(ofSource: book.sourceKey).child(named: book.mangaKey)
    }

    func place(of chapter: ChapterIdentifier) -> URL {
        place(of: chapter.mangaIdentifier).child(named: chapter.chapterKey)
    }

    func archive(of chapter: ChapterIdentifier) -> URL { place(of: chapter).appendingPathExtension("cbz") }

    func book(of chapter: ChapterIdentifier) -> URL { place(of: chapter).appendingPathExtension("epub") }

    func has(_ chapter: ChapterIdentifier) -> Bool {
        place(of: chapter).isDirectory || archive(of: chapter).exists || book(of: chapter).exists
    }

    func names(in bookFolder: URL) -> Set<String> {
        let kinds: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: bookFolder, includingPropertiesForKeys: Array(kinds))) ?? []
        return entries.reduce(into: []) { names, entry in
            guard !entry.lastPathComponent.hasPrefix(Self.unfinishedMark),
                  let kind = try? entry.resourceValues(forKeys: kinds) else { return }
            if kind.isDirectory == true {
                names.insert(entry.lastPathComponent)
            } else if kind.isRegularFile == true, ["cbz", "epub"].contains(entry.pathExtension) {
                names.insert(entry.deletingPathExtension().lastPathComponent)
            }
        }
    }

    @concurrent func names(of book: MangaIdentifier) async -> Set<String> { names(in: place(of: book)) }

    func pages(of chapter: ChapterIdentifier) -> [HonbakoKit.Page] {
        for file in [archive(of: chapter), book(of: chapter)] where file.exists { return BookFile.pages(of: file) }
        let files = place(of: chapter).files.filter { !$0.isDirectory }.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        let isNote = { (file: URL) in file.lastPathComponent.hasSuffix(OfflinePage.noteEnding) }
        let text = { (file: URL) in try? String(contentsOf: file, encoding: .utf8) }
        var pages = files.compactMap { file -> HonbakoKit.Page? in
            if BookFile.pictureKinds.contains(file.pathExtension) { return .init(.at(file)) }
            guard BookFile.textKinds.contains(file.pathExtension), !isNote(file) else { return nil }
            return text(file).map { .init(.written($0)) }
        }
        for note in files.filter(isNote) {
            guard let number = Int(note.lastPathComponent.dropLast(OfflinePage.noteEnding.count)),
                  pages.indices.contains(number - 1), let words = text(note) else { continue }
            pages[number - 1].note = words
        }
        return pages
    }

    @concurrent func read(_ chapter: ChapterIdentifier) async -> [HonbakoKit.Page] { pages(of: chapter) }

    func put(_ saved: URL, as chapter: ChapterIdentifier) throws {
        place(of: chapter.mangaIdentifier).makeFolder()
        let place = saved.isDirectory ? place(of: chapter) : LocalEPUB.isEPUB(saved) ? book(of: chapter) : archive(of: chapter)
        try FileManager.default.moveItem(at: saved, to: place)
    }

    func take(_ chapters: [ChapterIdentifier], awaited: Set<MangaIdentifier> = []) {
        var touched: Set<MangaIdentifier> = []
        for chapter in chapters where has(chapter) {
            place(of: chapter).erase()
            archive(of: chapter).erase()
            book(of: chapter).erase()
            touched.insert(chapter.mangaIdentifier)
        }
        for book in touched.subtracting(awaited) where names(in: place(of: book)).isEmpty { take(book) }
    }

    func take(_ book: MangaIdentifier) {
        place(of: book).erase()
        let source = place(ofSource: book.sourceKey)
        if source.files(hidden: true).isEmpty { source.erase() }
    }

    func leaveOutOfBackup() {
        root.makeFolder()
        var folder = root, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }
}
