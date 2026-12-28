import Foundation
import HonbakoKit
import UIKit

actor OwnFiles {
    static let shared = OwnFiles()

    private let saved = SavedBooks()
    private let watch: FolderWatch

    private init() {
        watch = FolderWatch(SeriesFolder.all) {
            try? await Task.sleep(for: .milliseconds(300))
            await OwnFiles.shared.look()
        }
    }

    static var inbox: URL { SeriesFolder.documents.appendingPathComponent("Inbox", isDirectory: true) }

    enum Destination {
        case series(String)
        case new(_ title: String, about: String? = nil, cover: UIImage? = nil)
        case itsOwn

        fileprivate var name: String? {
            switch self {
            case .series(let name), .new(let name, _, _): name
            case .itsOwn: nil
            }
        }
    }

    @discardableResult
    func add(_ file: URL, to destination: Destination = .itsOwn, title: String? = nil, volume: Float? = nil,
             chapter: Float? = nil) throws(BookFile.Problem) -> String {
        let isAllowed = file.startAccessingSecurityScopedResource()
        defer { if isAllowed { file.stopAccessingSecurityScopedResource() } }
        let id = try save(BookFile(file), as: Listing(file, destination, title: title, volume: volume, chapter: chapter), copying: true)
        Self.drop(file)
        return id
    }

    static func drop(_ file: URL) {
        if file.deletingLastPathComponent().standardizedFileURL == inbox.standardizedFileURL { file.erase() }
    }

    static func clearInbox(now: Date = .now) {
        let copies = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.addedToDirectoryDateKey])) ?? []
        for copy in copies {
            let came = (try? copy.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
            if let came, now.timeIntervalSince(came) > 3600 { copy.erase() }
        }
    }

    private struct Listing {
        let destination: Destination, title: String?, volume, chapter: Float?
        let name: String, asked: String

        init(_ file: URL, _ destination: Destination, title: String? = nil, volume: Float? = nil, chapter: Float? = nil) {
            (self.destination, self.title, self.volume, self.chapter) = (destination, title, volume, chapter)
            name = file.deletingPathExtension().lastPathComponent
            asked = (destination.name ?? name).normalized
        }
    }

    private func save(_ book: BookFile, as listing: Listing, copying: Bool) throws(BookFile.Problem) -> String {
        let details = book.details
        let id = SeriesFolder.id(for: listing.asked, isSaved: saved.has(listing.asked))
        let isNew = !saved.has(id)
        let folder = SeriesFolder(of: id)

        let name = BookName(book.url.lastPathComponent)
        let volume = listing.volume ?? details?.volume.map(Float.init) ?? name.volume?.first
        var number = listing.chapter
        if listing.volume == nil && number == nil {
            number = details?.number.flatMap(Float.init) ?? name.chapter?.first ?? saved.freeNumber(in: id)
        }

        var file = book.url
        if copying {
            do throws(BookFile.Problem) {
                let title = listing.title ?? listing.name
                file = try folder.take(book.url, as: listing.title == nil ? title : title.isEmpty ? Self.name(volume, number) ?? id : title.asFileName)
            } catch {
                if isNew { folder.removeIfEmpty() }
                throw error
            }
        }

        var chapter = HonbakoKit.Chapter(key: UUID().uuidString, dateUploaded: SavedBooks.Place(file).changed)
        chapter = details?.filling(chapter) ?? chapter
        (chapter.volumeNumber, chapter.chapterNumber) = (volume, number)
        chapter.title = listing.title.map { $0.isEmpty ? details?.title : $0 } ?? listing.name
        chapter.language = nil

        let series = isNew ? (series(id, for: book, details, listing.destination, in: folder), SavedBooks.Place(folder.url)) : nil
        saved.add(chapter, at: .init(file), to: id, new: series)
        Self.here.insert(FolderChange.mark(file.lastPathComponent, in: id))
        return id
    }

    private func series(_ id: String, for book: BookFile, _ details: ComicInfo?, _ destination: Destination, in folder: SeriesFolder) -> HonbakoKit.Manga {
        var series = HonbakoKit.Manga(sourceKey: FilesSource.key, key: id, title: id)
        series = details?.filling(series) ?? series
        var cover: URL?
        switch destination {
        case .new(let title, let about, let picture):
            series.title = title
            series.description = about ?? series.description
            cover = picture?.pngData().flatMap { folder.keepCover($0, kind: "png") }
        case .series:
            if let epub = book.epub { series.title = epub.series ?? id }
        case .itsOwn:
            break
        }
        cover = cover ?? book.cover.flatMap { folder.keepCover($0.data, kind: $0.kind) } ?? folder.cover
        series.cover = cover?.documentsLink()?.absoluteString
        return series
    }

    private static func name(_ volume: Float?, _ chapter: Float?) -> String? {
        let parts = [volume.map { "volume_\($0)" }, chapter.map { "chapter_\($0)" }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: "_")
    }

    func shelve(_ id: String) async {
        let found = await SavedBooks.ask { saved in saved.books().first { $0.key == id }.map { ($0, saved.chapters(of: id)) } }
        if let (book, chapters) = found { await Shelf.add(book, chapters: chapters) }
    }

    static func files(of series: String, in saved: SavedBooks) -> Set<URL> {
        let here = saved.booksHere(of: series).keys
        let known = Set(here.map(\.path))
        return Set(here).union(SeriesFolder.existing(series)?.books.filter { !known.contains($0.standardizedFileURL.path) } ?? [])
    }

    @discardableResult
    func delete(_ series: String, only some: Set<URL>? = nil) -> Bool {
        let here = saved.booksHere(of: series), folder = SeriesFolder.existing(series)
        let chosen = some.map { $0.intersection(here.keys) } ?? Self.files(of: series, in: saved)
        chosen.forEach { $0.erase() }
        let gone = here.filter { chosen.contains($0.key) && !$0.key.exists }
        let chapters = gone.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        Self.here.subtract(gone.keys.map { FolderChange.mark($0.lastPathComponent, in: series) })
        if saved.chapters(of: series).allSatisfy({ chapters.contains($0.key) }) {
            folder?.removeIfBookless()
            saved.remove(series: [series], chapters: [:])
        } else {
            saved.remove(series: [], chapters: [series: chapters])
        }
        return !chosen.contains(where: \.exists)
    }

    @discardableResult
    static func discard(_ series: String) async -> Bool {
        let book = HonbakoKit.Manga(sourceKey: FilesSource.key, key: series, title: series)
        await Shelf.remove([book.identifier])
        let isGone = await shared.delete(series)
        await MainActor.run {
            HonbakoLastSpreadStore.shared.forget(HonbakoLastSpreadStore.key(for: book))
            NotificationCenter.default.post(name: .shelfChanged, object: nil)
        }
        return isGone
    }

    func look() {
        SeriesFolder.all.makeFolder()
        let folders = Dictionary(SeriesFolder.all.files.filter(\.isDirectory).map { ($0.lastPathComponent.normalized, SeriesFolder($0)) }) { first, _ in first }
        let books = folders.mapValues(\.books)
        let change = FolderChange(saved: saved.files(), found: books.mapValues { $0.map(\.lastPathComponent) }, here: Self.here)
        saved.remove(series: change.seriesGone, chapters: change.chaptersGone)
        SavedCovers.mend(making: false)
        for (series, files) in books.sorted(by: { $0.key < $1.key }) {
            for file in files where change.isNew(file.lastPathComponent, in: series) {
                do { _ = try save(BookFile(file), as: Listing(file, .series(series)), copying: false) } catch {
                    AppLog.note("Left \(file.lastPathComponent) in the folder: \(error)")
                }
            }
        }
        Self.here = change.here
    }

    private static var here: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "Local.filesSeenHere") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "Local.filesSeenHere") }
    }
}

struct FolderChange {
    private(set) var seriesGone: Set<String> = [], chaptersGone: [String: Set<String>] = [:]
    let here: Set<String>
    private var known: Set<String> = []

    init(saved: [String: [String: String]], found: [String: [String]], here before: Set<String>) {
        here = Set(found.flatMap { series, files in [Self.mark("", in: series)] + files.map { Self.mark($0, in: series) } })
        for (series, files) in saved {
            let marks = files.mapValues { Self.mark($0, in: series) }
            known.formUnion(marks.values)
            let gone = Set(marks.filter { before.contains($0.value) && !here.contains($0.value) }.keys)
            let wasHere = !files.isEmpty || before.contains { $0.hasPrefix(series + "/") }
            if found[series] == nil, gone.count == files.count, wasHere {
                seriesGone.insert(series)
            } else if !gone.isEmpty {
                chaptersGone[series] = gone
            }
        }
    }

    func isNew(_ file: String, in series: String) -> Bool { !known.contains(Self.mark(file, in: series)) }

    static func mark(_ file: String, in series: String) -> String { series + "/" + file.normalized }
}
