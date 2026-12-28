import HonbakoKit
import UIKit

extension ReaderViewController {
    func honbakoLookElsewhere(olderThan age: TimeInterval = 5) {
        guard OwnServer(source: manga.sourceKey) != nil else { return }
        let book = manga.identifier
        Task { [weak self] in
            guard var news = await ServerPlaces.shared.news(in: book, olderThan: age), !news.isEmpty,
                  let self, !honbakoIsPreparingOpening, !honbakoIsClosing else { return }
            let found = placeToOffer(from: news)
            news[chapter.key] = nil
            await ServerPlaces.shared.take(news, in: book)
            if let found, !honbakoIsClosing { offer(found) }
        }
    }

    struct PlaceElsewhere {
        let chapter: HonbakoKit.Chapter, page: Int, at: Date?
    }

    func placeToOffer(from news: [String: ReadingPlace]) -> PlaceElsewhere? {
        guard kind != .text,
              let (key, place) = news.max(by: { ($0.value.at ?? .distantPast) < ($1.value.at ?? .distantPast) }), place.page > 0,
              let target = session.run.all.first(where: { $0.key == key }) else { return nil }
        let day = place.at ?? .distantPast
        if let turned = session.lastTurn, turned > day { return nil }
        if let known = LibraryDatabase.shared.onScreen.bookmark(of: session.identifier(of: chapter))?.dateRead, known > day { return nil }
        if key == chapter.key, session.place?.pages.contains(place.page) == true { return nil }
        guard key == chapter.key || session.canFetch(target) || OfflineShelf.device.has(session.identifier(of: target)) else { return nil }
        return .init(chapter: target, page: place.page, at: day > Date(timeIntervalSince1970: 0) ? day : nil)
    }

    private func offer(_ found: PlaceElsewhere) {
        let isHere = found.chapter.key == chapter.key
        let page = isHere && totalPages > 0 ? min(found.page, totalPages) : found.page
        let title = isHere ? String(localized: "Page \(page)") : String(localized: "\(name(of: found.chapter)), page \(page)")
        let detail = found.at.map {
            String(localized: "Read on another device, \(min($0, .now).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))")
        } ?? String(localized: "Read on another device")
        placeOffer.show(title, detail: detail, in: self) { [weak self] in
            guard let self, !honbakoIsClosing else { return }
            guard found.chapter.key == chapter.key else { return go(to: found.chapter, at: page) }
            if let book { book.honbakoMove(toCanonicalPage: page) } else { reader?.go(toPage: page) }
        }
        layoutReaderControls()
    }
}
