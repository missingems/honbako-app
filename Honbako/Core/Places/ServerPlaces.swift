import CoreData
import Foundation
import HonbakoKit
import UIKit

actor ServerPlaces {
    static let shared = ServerPlaces()

    typealias Opening = @Sendable (_ server: String, _ link: String) -> (any ServerMemory)?

    private let open: Opening
    private var toSend: PlacesToSend
    private var isSending = false
    private var joining: Set<MangaIdentifier> = []
    private var asking: [MangaIdentifier: Task<[String: ReadingPlace]?, Never>] = [:]
    private var answered: [MangaIdentifier: Date] = [:]
    private var unheard: Set<MangaIdentifier> = []
    private var silent: [String: Date] = [:]
    private var lastRound: Date?

    init(
        defaults: UserDefaults = .standard,
        open: @escaping Opening = { server, link in ServerSeries(link: link).flatMap { OwnServer(rawValue: server)?.memory(of: $0) } }
    ) {
        self.open = open
        toSend = PlacesToSend(in: defaults)
    }

    func join(_ book: HonbakoKit.Manga) async {
        let id = book.identifier
        guard let server = OwnServer(source: id.sourceKey), OwnServer.sharesPlaces(id.sourceKey),
              joining.insert(id).inserted else { return }
        defer { joining.remove(id) }
        let series = ServerSeries(source: id.sourceKey, id: id.mangaKey)
        let memory = server.memory(of: series)
        do {
            guard try await note(series, of: book, on: server, memory) else { return }
            await takeOver(try await memory.places(), in: id, joining: true)
            await ServerSyncStatus.shared.answered(OwnServer.key(of: id.sourceKey))
        } catch {
            AppLog.problem("Places on \(server.rawValue) for \(id) couldn’t be shared: \(error)")
            await failed(id.sourceKey, error)
        }
    }

    private func note(_ series: ServerSeries, of book: HonbakoKit.Manga, on server: OwnServer, _ memory: any ServerMemory) async throws -> Bool {
        let store = LibraryDatabase.shared
        let id = book.identifier
        let (isNoted, readUpTo) = await store.container.offMain { context in
            (context.book(id).link(to: server.rawValue) != nil, context.book(id).numberRead)
        }
        if isNoted { return false }
        try await memory.find()
        if let readUpTo { try await memory.markRead(upTo: readUpTo) }
        return await store.change("note a series on a server") { context in
            context.book(id).link(series.link, to: server.rawValue, title: book.title)
        } != nil
    }

    static func isNews(_ place: ReadingPlace, to known: ReadingPlace?) -> Bool {
        if let theirs = place.at, let ours = known?.at, theirs <= ours { return false }
        if place.isFinished { return known?.isFinished != true }
        if place.page == 0 || place.page == known?.page { return false }
        return place.at != nil || known?.at == nil
    }

    private func takeOver(_ places: [String: ReadingPlace], in book: MangaIdentifier, joining: Bool = false) async {
        guard !places.isEmpty else { return }
        let server = OwnServer(source: book.sourceKey)
        let taken = await LibraryDatabase.shared.seriesWrites.perform { context -> [(ChapterIdentifier, ReadingPlace)] in
            let now = Date()
            var taken: [(ChapterIdentifier, ReadingPlace)] = []
            for (key, place) in places {
                let chapter = ChapterIdentifier(sourceKey: book.sourceKey, mangaKey: book.mangaKey, chapterKey: key)
                let known = context.bookmark(of: chapter).map {
                    ReadingPlace(page: Int($0.progress), isFinished: $0.completed, at: $0.dateRead)
                }
                guard Self.isNews(place, to: known) else { continue }
                let date = place.at ?? now
                let bookmark = context.openBookmark(chapter)
                if place.page > 0 {
                    bookmark.move(to: place.page, isFinished: place.isFinished ? true : nil, on: date)
                } else {
                    (bookmark.completed, bookmark.dateRead) = (true, date)
                }
                (bookmark.readDeviceID, bookmark.readDeviceName) = (server?.rawValue, server?.rawValue.capitalized)
                taken.append((chapter, place))
            }
            guard let latest = taken.map({ $0.1.at ?? now }).max() else { return [] }
            let lastRead = context.book(book).place?.lastRead ?? .distantPast
            if joining || latest > lastRead { context.book(book).wasRead(on: latest) }
            return context.keep("take over places") ? taken : []
        }
        await MainActor.run {
            let center = NotificationCenter.default
            let finished = taken.filter(\.1.isFinished).map(\.0)
            if !finished.isEmpty { center.post(name: .chaptersRead, object: finished) }
            for (chapter, place) in taken where !place.isFinished {
                center.post(name: .pageReached, object: (chapter, place.page))
            }
        }
    }

    func news(in book: MangaIdentifier, olderThan age: TimeInterval = 5) async -> [String: ReadingPlace]? {
        let isUnheard = unheard.remove(book) != nil
        if let asked = asking[book] { return await asked.value }
        if !isUnheard, let answer = answered[book], -answer.timeIntervalSinceNow < age { return nil }
        let question = Task { await ask(about: book) }
        asking[book] = question
        defer { asking[book] = nil }
        return await question.value
    }

    func take(_ news: [String: ReadingPlace], in book: MangaIdentifier) async { await takeOver(news, in: book) }

    func catchUp(_ book: MangaIdentifier, within limit: Duration = .seconds(1)) async -> Bool {
        guard OwnServer(source: book.sourceKey) != nil else { return false }
        let server = OwnServer.key(of: book.sourceKey)
        if let since = silent[server], -since.timeIntervalSinceNow < 60 { return false }
        let (answers, answer) = AsyncStream<[String: ReadingPlace]?>.makeStream()
        Task {
            answer.yield(await news(in: book))
            answer.finish()
        }
        let clock = Task {
            try? await Task.sleep(for: limit)
            answer.finish()
        }
        var iterator = answers.makeAsyncIterator()
        let said = await iterator.next()
        clock.cancel()
        guard let said else {
            if !Task.isCancelled {
                silent[server] = Date()
                unheard.insert(book)
            }
            return false
        }
        guard let news = said else { return false }
        await takeOver(news, in: book)
        return true
    }

    @MainActor static func start() {
        let look = { _ = Task { await shared.catchUpWithRecentBooks() } }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in look() }
        look()
    }

    func catchUpWithRecentBooks() async {
        if let lastRound, -lastRound.timeIntervalSinceNow < 60 { return }
        lastRound = Date()
        await SourceList.shared.ready()
        await send()
        _ = await catchUp(with: Self.books(limit: 10) { _ in true })
    }

    func catchUp(server source: String) async -> Bool {
        silent[source] = nil
        await send()
        return await catchUp(with: Self.books { OwnServer.key(of: $0) == source })
    }

    static func hasBooks(from server: String) async -> Bool {
        await LibraryDatabase.shared.container.offMain { context in
            context.shelf.contains { $0.manga.map { OwnServer.key(of: $0.identifier.sourceKey) == server } == true }
        }
    }

    private func catchUp(with books: [MangaIdentifier]) async -> Bool {
        var isComplete = true
        for book in books {
            if Task.isCancelled { return false }
            if await AppFront.openBook == book { continue }
            if let since = silent[OwnServer.key(of: book.sourceKey)], -since.timeIntervalSinceNow < 60 {
                isComplete = false
                continue
            }
            if let news = await news(in: book) { await takeOver(news, in: book) }
        }
        return isComplete
    }

    private static func books(limit: Int = .max, where isWanted: @escaping @Sendable (String) -> Bool) async -> [MangaIdentifier] {
        await LibraryDatabase.shared.container.offMain { context in
            let shelf = context.shelf.compactMap { place in place.manga.map { (id: $0.identifier, read: place.lastRead ?? .distantPast) } }
            return shelf
                .filter { OwnServer(source: $0.id.sourceKey) != nil && OwnServer.sharesPlaces($0.id.sourceKey) && isWanted($0.id.sourceKey) }
                .sorted { $0.read > $1.read }.prefix(limit).map(\.id)
        }
    }

    private func ask(about book: MangaIdentifier) async -> [String: ReadingPlace]? {
        let source = book.sourceKey, server = OwnServer.key(of: source)
        guard OwnServer(source: source) != nil, OwnServer.sharesPlaces(source), !Choices.readsInPrivate.value else { return nil }
        let (links, unnoted) = await LibraryDatabase.shared.container.offMain { context in
            let stored = context.book(book)
            let links = stored.links.compactMap { row in row.trackerId.flatMap { server in row.id.map { (server: server, link: $0) } } }
            return (links, links.isEmpty && stored.isOnShelf ? stored.row?.book() : nil)
        }
        if let unnoted { await join(unnoted) }
        guard let memory = links.lazy.compactMap({ self.open($0.server, $0.link) }).first else { return unnoted == nil ? nil : [:] }

        let waiting = toSend.chapters(of: book)
        do {
            let places = try await memory.places().filter { !waiting.contains($0.key) }
            answered[book] = Date()
            silent[server] = nil
            await ServerSyncStatus.shared.answered(server)
            if !toSend.isEmpty { Task { await send() } }
            let known = await LibraryDatabase.shared.container.offMain { context in
                Dictionary(context.book(book).bookmarks.map {
                    ($0.chapterId, ReadingPlace(page: Int($0.progress), isFinished: $0.completed, at: $0.dateRead))
                }) { ($0.at ?? .distantPast) > ($1.at ?? .distantPast) ? $0 : $1 }
            }
            return places.filter { Self.isNews($0.value, to: known[$0.key]) }
        } catch {
            AppLog.problem("\(server) didn’t say where \(book) was left: \(error)")
            await failed(source, error)
            return nil
        }
    }

    private func failed(_ source: String, _ error: any Error) async {
        let server = OwnServer.key(of: source)
        if Self.isSilence(error) { silent[server] = Date() }
        await ServerSyncStatus.shared.failed(server, error)
    }

    static func isSilence(_ error: any Error) -> Bool { error as? SourceError == .unreachable }

    static func isSignedOut(_ error: any Error) -> Bool {
        error as? ServerMemoryError == .signedOut || error as? SourceError == .message("error.notSignedIn")
    }

    func tell(_ place: ReadingPlace, in chapters: [String], of book: MangaIdentifier) async {
        guard !chapters.isEmpty, OwnServer(source: book.sourceKey) == nil || OwnServer.sharesPlaces(book.sourceKey) else { return }
        let noted = await LibraryDatabase.shared.container.offMain { context in
            context.book(book).links.compactMap { row in
                row.trackerId.flatMap { server in row.id.map { (server: server, link: $0) } }
            }
        }
        let known = noted.filter { open($0.server, $0.link) != nil }
        guard !known.isEmpty else { return }
        toSend.add(known.flatMap { series in
            chapters.map { chapter in
                .init(server: series.server, link: series.link,
                      chapter: .init(sourceKey: book.sourceKey, mangaKey: book.mangaKey, chapterKey: chapter), place: place)
            }
        })
        await send()
    }

    func send() async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        var tried: Set<Int> = []
        while let (number, note) = toSend.next(besides: tried) {
            tried.insert(number)
            guard Self.isWanted(note), let memory = open(note.server, note.link) else {
                toSend.settle(number, arrived: true)
                continue
            }
            do {
                try await memory.keep(note.place, in: note.chapter.chapterKey)
                toSend.settle(number, arrived: true)
            } catch where Self.isSilence(error) || Self.isSignedOut(error) {
                tried.formUnion(toSend.numbers(forServerOf: note))
                if let series = ServerSeries(link: note.link) {
                    await ServerSyncStatus.shared.failed(OwnServer.key(of: series.source), error)
                }
            } catch {
                AppLog.problem("\(note.server) didn’t take the place in \(note.chapter): \(error)")
                toSend.settle(number, arrived: false)
            }
        }
    }

    private static func isWanted(_ note: PlacesToSend.Note) -> Bool {
        ServerSeries(link: note.link).map { OwnServer(source: $0.source) == nil || OwnServer.sharesPlaces($0.source) } ?? true
    }

    static func forget(source: String) async {
        guard let server = OwnServer(source: source) else { return }
        await shared.dropPlaces(for: source)
        await LibraryDatabase.shared.change("forget a server") { context in
            for row in context.all(LinkRow.self, NSPredicate(format: "trackerId == %@", server.rawValue))
            where row.id.flatMap(ServerSeries.init(link:))?.source == source {
                context.delete(row)
            }
        }
    }

    private func dropPlaces(for source: String) { toSend.drop { ServerSeries(link: $0.link)?.source == source } }
}
