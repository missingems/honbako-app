import Foundation
import HonbakoKit

enum OfflineState: Equatable, Sendable {
    case away
    case waiting
    case held
    case saving(page: Int, of: Int)
    case failed
    case kept

    var isUnderway: Bool {
        switch self {
        case .waiting, .held, .saving: true
        case .away, .failed, .kept: false
        }
    }
}

struct OfflineJob: Sendable, Identifiable {
    let id: ChapterIdentifier
    var book: HonbakoKit.Manga
    let chapter: HonbakoKit.Chapter
    var failed: Bool
    var byItself: Bool

    init(_ chapter: HonbakoKit.Chapter, of book: HonbakoKit.Manga, failed: Bool = false, byItself: Bool = false) {
        id = ChapterIdentifier(sourceKey: book.sourceKey, mangaKey: book.key, chapterKey: chapter.key)
        (self.book, self.chapter, self.failed, self.byItself) = (book, chapter, failed, byItself)
        self.book.chapters = nil
    }
}

struct OfflineList: Sendable {
    private(set) var jobs: [OfflineJob] = []

    init(_ jobs: [OfflineJob] = []) { self.jobs = jobs }

    var waiting: Int { jobs.count { !$0.failed && !$0.byItself } }
    var books: Set<MangaIdentifier> { Set(jobs.map(\.id.mangaIdentifier)) }

    mutating func add(_ new: [OfflineJob]) -> [OfflineJob] {
        var known = Set(jobs.lazy.filter { !$0.failed }.map(\.id))
        let added = new.filter { known.insert($0.id).inserted }
        remove { job in added.contains { $0.id == job.id } }
        jobs += added
        return added
    }

    mutating func adopt(_ asked: [ChapterIdentifier]) -> Bool {
        let places = jobs.indices.filter { jobs[$0].byItself && !jobs[$0].failed && asked.contains(jobs[$0].id) }
        for place in places { jobs[place].byItself = false }
        return !places.isEmpty
    }

    func next(besides busy: Set<String>, where mayStart: (OfflineJob) -> Bool = { _ in true }) -> [OfflineJob] {
        var busy = busy
        let ready = jobs.filter { !$0.failed && mayStart($0) }
        return (ready.filter { !$0.byItself } + ready.filter(\.byItself)).filter { busy.insert($0.id.sourceKey).inserted }
    }

    mutating func fail(_ id: ChapterIdentifier) {
        if let index = jobs.firstIndex(where: { $0.id == id }) { jobs[index].failed = true }
    }

    @discardableResult
    mutating func remove(where matches: (OfflineJob) -> Bool) -> [OfflineJob] {
        let gone = jobs.filter(matches)
        if !gone.isEmpty { jobs.removeAll(where: matches) }
        return gone
    }
}

extension OfflineList: Codable {
    private struct Line: Codable {
        let book: Int
        let chapter: HonbakoKit.Chapter
        let failed: Bool
        let byItself: Bool?
    }

    private enum Part: String, CodingKey { case books, chapters }

    init(from decoder: any Decoder) throws {
        let parts = try decoder.container(keyedBy: Part.self)
        let books = try parts.decode([HonbakoKit.Manga].self, forKey: .books)
        self.init(try parts.decode([Line].self, forKey: .chapters).compactMap { line in
            guard books.indices.contains(line.book) else { return nil }
            return OfflineJob(line.chapter, of: books[line.book], failed: line.failed, byItself: line.byItself ?? false)
        })
    }

    func encode(to encoder: any Encoder) throws {
        var books: [HonbakoKit.Manga] = [], places: [MangaIdentifier: Int] = [:]
        let lines = jobs.map { job -> Line in
            let place = places[job.id.mangaIdentifier] ?? books.count
            if place == books.count {
                places[job.id.mangaIdentifier] = place
                books.append(job.book)
            }
            return Line(book: place, chapter: job.chapter, failed: job.failed, byItself: job.byItself ? true : nil)
        }
        var parts = encoder.container(keyedBy: Part.self)
        try parts.encode(books, forKey: .books)
        try parts.encode(lines, forKey: .chapters)
    }
}

struct OfflineListFile: Sendable {
    let shelf: OfflineShelf
    let earlier: String?

    private var url: URL { shelf.root.appendingPathComponent(".waiting.json") }

    func open() -> OfflineList {
        shelf.desks.erase()
        if let data = try? Data(contentsOf: url), var list = try? JSONDecoder().decode(OfflineList.self, from: data) {
            list.remove { shelf.has($0.id) }
            return list
        }
        guard let earlier else { return OfflineList() }
        let list = OfflineEarlierDownloads(shelf: shelf, queueKey: earlier).takeOver()
        save(list)
        return list
    }

    func save(_ list: OfflineList) {
        do {
            shelf.root.makeFolder()
            try JSONEncoder().encode(list).write(to: url, options: .atomic)
        } catch {
            AppLog.problem("The chapters waiting to be kept weren't saved: \(error)")
        }
    }
}

struct OfflineEarlierDownloads {
    let shelf: OfflineShelf
    let queueKey: String

    private struct Entry: Decodable {
        let manga: HonbakoKit.Manga
        let chapter: HonbakoKit.Chapter
    }

    func takeOver() -> OfflineList {
        let preferences = UserDefaults.standard
        let queue = preferences.data(forKey: queueKey).flatMap { try? JSONDecoder().decode([String: [Entry]].self, from: $0) } ?? [:]
        var list = OfflineList()
        for source in queue.keys.sorted() { _ = list.add(queue[source, default: []].map { OfflineJob($0.chapter, of: $0.manga) }) }
        let waiting = Set(list.jobs.map(\.id))
        for source in shelf.root.files where source.isDirectory {
            for book in source.files where book.isDirectory {
                for folder in book.files(hidden: true) where folder.lastPathComponent.hasPrefix(OfflineShelf.unfinishedMark) {
                    if folder.appendingPathComponent(".failed").exists, let job = failedJob(in: folder), !waiting.contains(job.id),
                       !shelf.has(job.id) { _ = list.add([job]); list.fail(job.id) }
                    folder.erase()
                }
                if book.files(hidden: true).isEmpty { book.erase() }
            }
        }
        preferences.removeObject(forKey: queueKey)
        return list
    }

    private func failedJob(in folder: URL) -> OfflineJob? {
        guard let info = ComicInfo(folder: folder), let book = info.book, let chapter = info.chapter else { return nil }
        return OfflineJob(chapter, of: book)
    }
}
