import Foundation
import HonbakoKit
import ZIPFoundation

private extension HonbakoKit.Page {
    var isFromFile: Bool {
        switch leaf {
        case .written, .packed: true
        default: false
        }
    }
}

struct ChapterSaver: Sendable {
    typealias Progress = @Sendable (_ page: Int, _ count: Int) async -> Void

    enum Trouble: Error {
        case sourceMissing
        case noPages
        case siteClosed
        case page(Int, any Error)
    }

    var findSource: @Sendable (String) async -> HonbakoKit.Source? = { await SourceList.shared.source($0) }
    var makesArchives: @Sendable () -> Bool = { Choices.savesAsArchive.value }
    var pagesAtOnce: @Sendable () -> Int = { Choices.savesPagesTogether.value ? 5 : 1 }
    var secondTry: Duration = .seconds(2)

    @concurrent func save(_ job: OfflineJob, on desk: URL, progress: @escaping Progress) async throws -> URL {
        let folder = desk.appendingPathComponent("pages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let source = await findSource(job.id.sourceKey) else { throw Trouble.sourceMissing }
        let pages = try await pageList(of: job, from: source)
        guard !OnePageScan.isClosedNotice(pages) else { throw Trouble.siteClosed }

        await progress(0, pages.count)
        if let page = pages.first, page.isFromFile, let book = ServerBook(source: job.id.sourceKey, chapter: job.id.chapterKey).file {
            let kept = desk.appendingPathComponent("chapter.epub")
            try FileManager.default.copyItem(at: book, to: kept)
            await progress(pages.count, pages.count)
            return kept
        }
        try await write(pages, from: source, to: folder, progress: progress)

        var chapter = job.chapter
        chapter.language = chapter.language ?? source.languages.first
        ComicInfo(job.book, chapter).write(to: folder)
        try Task.checkCancellation()
        return makesArchives() ? archived(folder, on: desk) : folder
    }

    private func pageList(of job: OfflineJob, from source: HonbakoKit.Source) async throws -> [HonbakoKit.Page] {
        do {
            let pages = try await source.loadPages(manga: job.book, chapter: job.chapter)
            if !pages.isEmpty { return pages }
        } catch {
            try Task.checkCancellation()
            AppLog.note("The page list of \(job.id.chapterKey) failed, asking once more: \(error)")
        }
        try await Task.sleep(for: secondTry)
        let pages = try await source.loadPages(manga: job.book, chapter: job.chapter)
        guard !pages.isEmpty else { throw Trouble.noPages }
        return pages
    }

    private func write(_ pages: [HonbakoKit.Page], from source: HonbakoKit.Source, to folder: URL, progress: Progress) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            func start(_ index: Int) {
                guard pages.indices.contains(index) else { return }
                let page = pages[index], number = index + 1
                group.addTask {
                    do { try await OfflinePage(page, from: source).write(as: number, in: folder) } catch { throw Trouble.page(number, error) }
                }
            }
            let atOnce = max(1, pagesAtOnce())
            (0..<atOnce).forEach(start)
            var written = 0
            while try await group.next() != nil {
                written += 1
                await progress(written, pages.count)
                start(written + atOnce - 1)
            }
        }
    }

    private func archived(_ folder: URL, on desk: URL) -> URL {
        let archive = desk.appendingPathComponent("chapter.cbz")
        do {
            try FileManager.default.zipItem(at: folder, to: archive, shouldKeepParent: false)
            return archive
        } catch {
            AppLog.problem("A kept chapter stays a folder, as making an archive failed: \(error)")
            return folder
        }
    }

    func saveCover(of book: HonbakoKit.Manga, on shelf: OfflineShelf) async {
        let folder = shelf.place(of: book.identifier), file = folder.appendingPathComponent("cover.png")
        guard folder.isDirectory, !file.exists, let url = book.cover.flatMap(URL.init(string:)),
              let source = await findSource(book.sourceKey) else { return }
        let request = await source.imageRequest(for: url, context: nil)
        guard let (picture, response) = try? await URLSession.shared.data(for: request, delegate: Redirects.Unsigned()),
              (response as? HTTPURLResponse).map({ $0.statusCode / 100 == 2 }) ?? true,
              folder.isDirectory, !file.exists else { return }
        try? picture.write(to: file, options: .atomic)
    }
}
