import CoreData
import Foundation
import HonbakoKit

actor ServerPlaces {
    static let shared = ServerPlaces()

    typealias Opening = @Sendable (_ server: String, _ link: String) -> (any ServerMemory)?

    private let open: Opening
    private var toSend: PlacesToSend
    private var isSending = false
    private var joining: Set<MangaIdentifier> = []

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
            await takeOver(try await memory.places(), in: id)
        } catch {
            AppLog.problem("Places on \(server.rawValue) for \(id) couldn’t be shared: \(error)")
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
        return place.isFinished ? known?.isFinished != true : place.page != 0
    }

    private func takeOver(_ places: [String: ReadingPlace], in book: MangaIdentifier) async {
        guard !places.isEmpty else { return }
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
                if place.isFinished {
                    _ = context.finish([chapter], on: date)
                } else {
                    context.openBookmark(chapter).move(to: place.page, isFinished: false, on: date)
                }
                taken.append((chapter, place))
            }
            guard let latest = taken.map({ $0.1.at ?? now }).max() else { return [] }
            context.book(book).wasRead(on: latest)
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

    func tell(_ place: ReadingPlace, in chapters: [String], of book: MangaIdentifier) async {
        guard !chapters.isEmpty else { return }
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
            guard let memory = open(note.server, note.link) else {
                toSend.settle(number, arrived: true)
                continue
            }
            do {
                try await memory.keep(note.place, in: note.chapter.chapterKey)
                toSend.settle(number, arrived: true)
            } catch {
                AppLog.problem("\(note.server) didn’t take the place in \(note.chapter): \(error)")
                toSend.settle(number, arrived: false)
            }
        }
    }

    static func forget(source: String) async {
        guard let server = OwnServer(source: source) else { return }
        await LibraryDatabase.shared.change("forget a server") { context in
            for row in context.all(LinkRow.self, NSPredicate(format: "trackerId == %@", server.rawValue))
            where row.id.flatMap(ServerSeries.init(link:))?.source == source {
                context.delete(row)
            }
        }
    }
}
