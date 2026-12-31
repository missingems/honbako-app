import HonbakoKit
import UIKit

@MainActor
final class HonbakoRemoteDesk {
    static let shared = HonbakoRemoteDesk()

    private var kept: (books: [HonbakoBook], sources: [HonbakoRemoteSource], at: ContinuousClock.Instant)?
    private static let freshFor = Duration.seconds(30)
    var names: () async -> [String: String] = {
        Dictionary(await SourceList.shared.entries().map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
    var books: () async -> [HonbakoBook] = {
        let store = HonbakoAutomationService.shared.store()
        await store.refresh()
        return store.library
    }

    func answer(_ ask: HonbakoRemoteAsk) async -> HonbakoRemoteAnswer {
        switch ask {
            case .devices: return .devices([], mayNotSearch: false)
            case .place: return .place(.init(HonbakoWatchTurns.shared.placeForRemote))
            case .page(let data):
                guard let message = HonbakoWatchMessage(data: data) else { return .page(taken: false) }
                return .page(taken: HonbakoWatchTurns.shared.takeFromRemote(message))
            case .shelf(let source, let from): return .shelf(await shelf(source, from: from))
            case .cover(let source, let manga): return .cover(await cover(source, manga))
            case .open(let source, let manga): return await open(source, manga)
        }
    }

    private func library(from start: Int) async -> (books: [HonbakoBook], sources: [HonbakoRemoteSource]) {
        if let kept, start > 0 || .now - kept.at < .seconds(3), .now - kept.at < Self.freshFor { return (kept.books, kept.sources) }
        let books = Self.ordered(await books())
        let names = await names()
        var seen: Set<String> = []
        let sources = books.map(\.sourceKey).filter { seen.insert($0).inserted }
            .compactMap { key in names[key].map { HonbakoRemoteSource(id: key, name: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        kept = (books, sources, .now)
        return (books, sources)
    }

    static func ordered(_ books: [HonbakoBook]) -> [HonbakoBook] {
        books.sorted { one, other in
            switch (one.lastRead, other.lastRead) {
                case let (one?, other?): one > other
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): one.title.localizedStandardCompare(other.title) == .orderedAscending
            }
        }
    }

    private func shelf(_ source: String?, from: Int) async -> HonbakoRemoteShelf {
        let start = max(0, from), library = await library(from: start)
        let books = source.map { source in library.books.filter { $0.sourceKey == source } } ?? library.books
        return .init(total: books.count, from: start, books: books.dropFirst(start).prefix(HonbakoRemoteShelf.stretch).map { book in
            .init(source: book.sourceKey, manga: book.manga.key, title: String(book.title.prefix(120)),
                  detail: book.shelfDetail.map { String($0.prefix(80)) }, share: book.readShare)
        }, sources: start == 0 ? Array(library.sources.prefix(100)) : [])
    }

    private func book(_ source: String, _ manga: String) async -> HonbakoBook? {
        await library(from: 1).books.first { $0.sourceKey == source && $0.manga.key == manga }
    }

    private func cover(_ source: String, _ manga: String) async -> Data? {
        guard let book = await book(source, manga), let cover = await HonbakoCoverArtworkLoader.shared.loadCover(for: book) else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.small(cover) }.value
    }

    nonisolated static func small(_ cover: UIImage) -> Data? {
        guard cover.size.width > 0, cover.size.height > 0 else { return nil }
        let scale = min(1, 280 / cover.size.width, 420 / cover.size.height)
        let size = CGSize(width: (cover.size.width * scale).rounded(), height: (cover.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { _ in cover.draw(in: CGRect(origin: .zero, size: size)) }
        for quality in [0.7, 0.5, 0.3, 0.1] {
            if let data = picture.jpegData(compressionQuality: quality), data.count <= HonbakoRemoteShelf.coverSize { return data }
        }
        return nil
    }

    private func open(_ source: String, _ manga: String) async -> HonbakoRemoteAnswer {
        guard UIApplication.shared.applicationState == .active,
              let shelf = AppFront.window?.rootViewController as? HonbakoGridViewController,
              let link = HonbakoWidgetSnapshot.resumeURL(source: source, manga: manga) else { return .behind }
        shelf.openWidgetURL(link)
        return .opening
    }
}
