import Combine
import CoreData
import Foundation
import UIKit
import WidgetKit

@MainActor
final class HonbakoWidgetPublisher {
    static let shared = HonbakoWidgetPublisher()
    private static let directory = HonbakoWidgetSnapshot.containerURL
    private var observations: Set<AnyCancellable> = []
    private var refreshTask: Task<Void, Never>?
    private var needsRefresh = false
    private var needsForcedReload = false
    private var isRefreshing = false
    private var lastTimelineReload = Date.distantPast
    private var pendingKinds: Set<String> = []
    private var hasToldAll = false
    private var published: HonbakoWidgetSnapshot?
    private let covers = HonbakoWidgetCovers()
    private static let coverWait: Duration = .milliseconds(500)

    func opened(_ book: HonbakoBook) { covers.open(book) }

    func start() {
        guard observations.isEmpty else { return }
        covers.settled = { [weak self] in self?.schedule() }
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.covers.tryAgain() } }
            .store(in: &observations)
        for name in [Notification.Name.NSManagedObjectContextDidSave, .shelfChanged, .readingChanged,
                     .chaptersUnread, .pageReached,
                     HonbakoProStore.entitlementChangedNotification, .init("Honbako.Widgets.Entitlement"),
                     HonbakoCoverArtworkLoader.batchPreparedNotification,
                     UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.schedule() }
                .store(in: &observations)
        }
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in await self?.publish(forceReload: true) }
            }.store(in: &observations)
        schedule()
    }

    private static var isAway: Bool { UIApplication.shared.applicationState == .background }

    private func schedule() {
        refreshTask?.cancel()
        let time = Self.isAway ? HonbakoBackgroundTask("Update reading widgets") : nil
        refreshTask = Task { [weak self] in
            defer { time?.end() }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.refreshTask = nil
            await self?.publish()
        }
    }

    func publish(forceReload: Bool = false) async {
        guard let directory = Self.directory else { return }
        guard !isRefreshing else {
            needsRefresh = true
            needsForcedReload = needsForcedReload || forceReload
            return
        }
        isRefreshing = true
        let background = HonbakoBackgroundTask("Update reading widgets")
        defer { background.end() }
        await refresh(in: directory, forceReload: forceReload)
        while needsForcedReload {
            (needsRefresh, needsForcedReload) = (false, false)
            await refresh(in: directory, forceReload: true)
        }
        isRefreshing = false
        if needsRefresh {
            needsRefresh = false
            schedule()
        }
    }

    private func refresh(in directory: URL, forceReload: Bool) async {
        do {
            let now = Date.now
            let proExpiry = HonbakoProStore.shared.widgetAccessExpiration
            let (snapshot, books) = try await LibraryDatabase.ready().container.performBackgroundTask { context in
                try Self.capture(context: context, now: now, proExpiry: proExpiry)
            }
            let named = books.compactMap(HonbakoWidgetFiles.Cover.init)
            let missing = await Task.detached(priority: .utility) { HonbakoWidgetFiles.missing(named, in: directory) }.value
            if UIApplication.shared.applicationState == .active { covers.fetch(books, missing: missing) }
            if !missing.isEmpty { await covers.wait(atMost: Self.coverWait) }
            var images = covers.pictures
            for book in books where book.coverVolume == nil {
                guard let name = HonbakoWidgetFiles.Cover(book)?.name, missing.contains(name), images[name] == nil else { continue }
                images[name] = HonbakoCoverArtworkLoader.shared.cachedCover(for: book)
            }
            let previous = published
            let written = try await Task.detached(priority: .utility) { [images] in
                try HonbakoWidgetFiles.write(snapshot, covers: named, images: images, replacing: previous, in: directory)
            }.value
            covers.wrote(Set(named.flatMap(\.names)).intersection(images.keys), for: named)
            published = written.snapshot
            pendingKinds.formUnion(written.changedKinds)
            if !hasToldAll, !Self.isAway {
                hasToldAll = true
                pendingKinds = [HonbakoWidgetSnapshot.resumeKind, HonbakoWidgetSnapshot.updatesKind, HonbakoWidgetSnapshot.timeKind]
            }
            let isLate = Self.isAway && (written.changedKinds.contains(HonbakoWidgetSnapshot.resumeKind) || written.coversChanged)
            if forceReload || isLate || written.accessChanged || now.timeIntervalSince(lastTimelineReload) >= 60 {
                lastTimelineReload = now
                for kind in pendingKinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
                pendingKinds.removeAll()
            }
        } catch {
            AppLog.problem("Widget snapshot update failed: \(error.localizedDescription)")
        }
    }

    nonisolated static func capture(context: NSManagedObjectContext, now: Date,
                                     proExpiry: Date?) throws -> (HonbakoWidgetSnapshot, [HonbakoBook]) {
        let historyRequest = BookmarkRow.everyRow()
        historyRequest.predicate = NSPredicate(format: "chapter.manga.libraryObject != nil AND dateRead > %@", Date.distantPast as NSDate)
        historyRequest.sortDescriptors = BookmarkRow.newestFirst
        historyRequest.fetchLimit = 1
        let history = try context.fetch(historyRequest).first
        var coverBooks: [HonbakoBook] = []
        var resume: HonbakoWidgetSnapshot.Book?
        if let history, let manga = context.book(history.identifier.mangaIdentifier).row {
            resume = widgetBook(manga: manga, chapter: history.chapter)
            resume?.page = history.completed ? nil : max(1, Int(history.progress))
            resume?.totalPages = history.total > 0 ? Int(history.total) : nil
            coverBooks.append(shelfBook(of: manga, context: context))
        }
        var updates: [HonbakoWidgetSnapshot.Book] = []
        var days: [HonbakoWidgetSnapshot.ReadingDay] = []
        if HonbakoWidgetSnapshot.hasPro(expiresAt: proExpiry, at: now) {
            let updateRequest = NewChapterRow.fetchRequest()
            updateRequest.predicate = NSPredicate(format: "viewed == NO AND chapter.manga.libraryObject != nil AND chapter.locked == NO AND (chapter.history == nil OR chapter.history.completed == NO)")
            updateRequest.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            let records = try context.fetch(updateRequest)
            var indices: [String: Int] = [:]
            var oldest: [String: Int16] = [:]
            for record in records {
                guard let chapter = record.chapter, let manga = chapter.manga,
                      ChapterNotificationPolicy.matchesFilters(chapter.asGiven(), languageFilter: manga.langFilter,
                          scanlatorFilter: manga.scanlatorFilter ?? []) else { continue }
                let id = manga.sourceId + "\u{0}" + manga.id
                if let index = indices[id] {
                    updates[index].updateCount += 1
                    if chapter.sourceOrder > oldest[id, default: .min] {
                        oldest[id] = chapter.sourceOrder
                        updates[index].chapterKey = chapter.id
                        updates[index].chapter = label(of: chapter, in: manga)
                    }
                } else if updates.count < 6 {
                    indices[id] = updates.count
                    oldest[id] = chapter.sourceOrder
                    var item = widgetBook(manga: manga, chapter: chapter)
                    item.updateCount = 1
                    item.chapterKey = chapter.id
                    updates.append(item)
                    if !coverBooks.contains(where: { $0.id == manga.identifier }) { coverBooks.append(shelfBook(of: manga, context: context)) }
                }
            }
            let request = SittingRow.fetchRequest()
            let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now)) ?? now
            request.predicate = NSPredicate(format: "endDate >= %@", weekStart as NSDate)
            let sessions = try context.fetch(request).compactMap { session -> (start: Date, end: Date)? in
                guard let start = session.startDate, let end = session.endDate, end >= start else { return nil }
                return (start, end)
            }
            days = HonbakoWidgetSnapshot.readingDays(sessions: sessions, now: now)
        }
        let library = context.shelf
        let checked = library.map(\.lastUpdatedChapters).max()
        return (.init(generatedAt: now, proExpiresAt: proExpiry, resume: resume,
                      updates: updates, readingDays: days, libraryCheckedAt: checked), coverBooks)
    }

    nonisolated private static func shelfBook(of manga: SeriesRow, context: NSManagedObjectContext) -> HonbakoBook {
        let volumes = manga.chapters?.count ?? 0
        guard HonbakoSeriesVolumes.opensVolumes(sourceKey: manga.sourceId, volumeCount: volumes, itemsAreChapters: nil) else {
            return HonbakoBook(manga: manga.book())
        }
        let kept = try? HonbakoShelfChapters.read(of: [manga.identifier], context: context)[manga.identifier]
        let read = try? HonbakoShelfBookmark.newest(of: manga.identifier, context: context)
        return HonbakoBook(manga: manga.book(), volumeCount: volumes,
                           itemsAreChapters: kept?.areChapters(sourceKey: manga.sourceId), lastReadChapter: read?.chapter)
    }

    nonisolated private static func widgetBook(manga: SeriesRow, chapter: ChapterRow?) -> HonbakoWidgetSnapshot.Book {
        .init(sourceID: manga.sourceId, mangaID: manga.id, title: manga.title, chapter: chapter.flatMap { label(of: $0, in: manga) })
    }

    nonisolated private static func label(of chapter: ChapterRow, in manga: SeriesRow) -> String? {
        if HonbakoSeriesVolumes.keepsVolumes(sourceKey: manga.sourceId) { return HonbakoSeriesVolumes.title(for: chapter.asGiven()) }
        guard let number = chapter.chapter else { return chapter.title }
        return String(localized: "Chapter \(String(format: "%g", number.doubleValue))")
    }
}
