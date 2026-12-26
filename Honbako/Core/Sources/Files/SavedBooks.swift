import CoreData
import Foundation
import HonbakoKit

struct SavedBooks {
    struct Place: Sendable {
        let path: String, made, changed: Date?

        init(path: String, made: Date? = nil, changed: Date? = nil) { (self.path, self.made, self.changed) = (path, made, changed) }

        init(_ url: URL) {
            let dates = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            self.init(path: url.path(inside: SeriesFolder.documents) ?? url.path, made: dates?.creationDate, changed: dates?.contentModificationDate)
        }
    }

    struct Series: Hashable, Identifiable, Sendable { let id, title: String, count: Int, cover: String? }

    @concurrent
    static func ask<Answer: Sendable>(_ question: @Sendable (SavedBooks) -> Answer) async -> Answer { question(SavedBooks()) }

    private let store = LibraryDatabase.shared
    private static let source = FilesSource.key

    func has(_ series: String) -> Bool {
        reading { $0.book(Self.id(series)).isStored }
    }

    func series(with words: String? = nil) -> [Series] {
        reading { context in
            rows(words, context).map { Series(id: $0.id, title: $0.title, count: $0.chapters?.count ?? 0, cover: $0.cover) }
        }
    }

    func books(with words: String? = nil) -> [HonbakoKit.Manga] {
        reading { context in rows(words, context).map { $0.book() } }
    }

    func chapters(of series: String) -> [HonbakoKit.Chapter] {
        reading { context in chapters(series, context).map { $0.asGiven() } }
    }

    func has(volume: Float?, chapter: Float?, in series: String) -> Bool {
        reading { context in chapters(series, context).contains { $0.volume.known == volume && $0.chapter.known == chapter } }
    }

    func freeNumber(in series: String) -> Float {
        let taken = reading { context in Set(chapters(series, context).compactMap(\.chapter.known)) }
        return (1...).lazy.map(Float.init).first { !taken.contains($0) } ?? 1
    }

    func path(of chapter: String, in series: String) -> String? {
        reading { $0.chapter(Self.id(chapter, of: series))?.fileInfo?.path }
    }

    func files() -> [String: [String: String]] {
        reading { context in
            rows(nil, context).reduce(into: [:]) { files, series in
                let named = chapters(series.id, context).compactMap { chapter in
                    chapter.fileInfo?.path.map { (chapter.id, ($0 as NSString).lastPathComponent) }
                }
                files[series.id] = Dictionary(named) { first, _ in first }
            }
        }
    }

    func add(_ chapter: HonbakoKit.Chapter, at place: Place, to series: String, new: (book: HonbakoKit.Manga, place: Place)? = nil) {
        inTurn { context in
            let id = Self.id(series)
            var row = context.book(id).row
            if row == nil, let new {
                row = context.book(new.book.identifier).store(new.book)
                row?.fileInfo = saved(new.place, context)
            }
            guard let row else { return }
            let others = chapters(series, context)
            var order = others.first.map { Int($0.sourceOrder) - 1 } ?? 0
            if order < Int(Int16.min) {
                for (index, other) in others.enumerated() { other.sourceOrder = Int16(clamping: index + 1) }
                order = 0
            }
            context.book(id).add(chapter, at: order, to: row).fileInfo = saved(place, context)
        }
    }

    func correct(covers: [String: String]) {
        inTurn { context in
            for (series, cover) in covers { context.book(Self.id(series)).row?.cover = cover }
        }
    }

    private func saved(_ place: Place, _ context: NSManagedObjectContext) -> FileRow {
        let row = FileRow(context: context)
        (row.path, row.dateCreated, row.dateModified) = (place.path, place.made, place.changed)
        return row
    }

    func remove(series gone: Set<String>, chapters: [String: Set<String>]) {
        if gone.isEmpty && chapters.isEmpty { return }
        inTurn { context in
            for (series, some) in chapters { forget(self.chapters(series, context).filter { some.contains($0.id) }, context) }
            for series in gone {
                forget(self.chapters(series, context), context)
                if let row = context.book(Self.id(series)).row, row.libraryObject == nil { forget(row, context) }
            }
        }
    }

    private func forget(_ chapters: [ChapterRow], _ context: NSManagedObjectContext) {
        for row in chapters {
            row.fileInfo.map(context.delete)
            context.delete(row)
        }
    }

    private func forget(_ series: SeriesRow, _ context: NSManagedObjectContext) {
        series.fileInfo.map(context.delete)
        context.delete(series)
    }

    private static func id(_ series: String) -> MangaIdentifier { .init(sourceKey: source, mangaKey: series) }
    private static func id(_ chapter: String, of series: String) -> ChapterIdentifier {
        .init(sourceKey: source, mangaKey: series, chapterKey: chapter)
    }

    private func chapters(_ series: String, _ context: NSManagedObjectContext) -> [ChapterRow] {
        context.book(Self.id(series)).chapters
    }

    private func rows(_ words: String?, _ context: NSManagedObjectContext) -> [SeriesRow] {
        let request = SeriesRow.everyRow()
        request.predicate = NSPredicate(format: "sourceId == %@", Self.source)
        let all = (try? context.fetch(request)) ?? []
        let words = words ?? ""
        return all.filter { words.isEmpty || $0.title.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            .sorted { ($0.fileInfo?.dateCreated ?? .distantPast) > ($1.fileInfo?.dateCreated ?? .distantPast) }
    }

    private func reading<Answer>(_ body: (NSManagedObjectContext) -> Answer) -> Answer {
        let context = store.container.newBackgroundContext()
        return context.performAndWait { body(context) }
    }

    private func inTurn<Answer>(_ body: (NSManagedObjectContext) -> Answer) -> Answer {
        store.seriesWrites.performAndWait { context in
            let answer = body(context)
            if context.hasChanges {
                do { try context.save() } catch { AppLog.problem("The reader's files weren't saved: \(error)") }
            }
            return answer
        }
    }
}
