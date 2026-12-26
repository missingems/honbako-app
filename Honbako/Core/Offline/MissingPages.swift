import Foundation
import HonbakoKit

struct MissingPages: Sendable {
    enum Outcome: Equatable {
        case savingAgain(Int)
        case nothingMissing
        case sourceUnavailable
    }

    struct Findings {
        var missing: [HonbakoKit.Chapter] = []
        var settled: [HonbakoKit.Chapter] = []
        var unasked = 0
    }

    private static let checkedKey = "Downloads.placeholderRepairs.113"
    private static let looksLeftKey = "Downloads.placeholderRepairs.113.passesLeft"
    private static let looks = 5

    var keeper = OfflineKeeper.shared
    var allowed: @Sendable () async -> Bool = { await HonbakoProStore.shared.hasPro }
    var findSource: @Sendable (String) async -> HonbakoKit.Source? = { await SourceList.shared.source($0) }

    func fix(_ book: HonbakoKit.Manga, chapters: [HonbakoKit.Chapter]) async -> Outcome {
        guard await allowed() else { return .nothingMissing }
        await HonbakoCatalogBootstrap.shared.prepare()
        let findings = await look(at: chapters, of: book, from: await findSource(book.sourceKey))
        guard findings.missing.isEmpty else {
            await saveAgain(findings.missing, of: book)
            return .savingAgain(findings.missing.count)
        }
        return findings.unasked > 0 ? .sourceUnavailable : .nothingMissing
    }

    func fixAll() async {
        let preferences = UserDefaults.standard, shelf = keeper.shelf
        let left = preferences.object(forKey: Self.looksLeftKey) as? Int ?? Self.looks
        guard left > 0, await allowed() else { return }
        let kept = await Task.detached { OnePageScan.seriesFolders(in: shelf.root) }.value
        guard !kept.isEmpty else { return preferences.set(0, forKey: Self.looksLeftKey) }
        await HonbakoCatalogBootstrap.shared.prepare()

        var checked = Set(preferences.stringArray(forKey: Self.checkedKey) ?? [])
        func check(_ findings: Findings, of book: HonbakoKit.Manga) async {
            let answered = findings.missing + findings.settled
            guard !answered.isEmpty else { return }
            checked.formUnion(answered.map { id($0, of: book).description })
            preferences.set(Array(checked), forKey: Self.checkedKey)
            if !findings.missing.isEmpty { await saveAgain(findings.missing, of: book) }
        }

        var unasked = 0
        for (book, findings) in await sharedPictures(besides: checked) {
            unasked += findings.unasked
            await check(findings, of: book)
        }
        for (book, chapters) in await shelvedBooks(in: kept) {
            let unchecked = chapters.filter { !checked.contains(id($0, of: book).description) }
            guard !unchecked.isEmpty else { continue }
            let findings = await look(at: unchecked, of: book, from: await findSource(book.sourceKey))
            unasked += findings.unasked
            await check(findings, of: book)
        }
        preferences.set(unasked == 0 ? 0 : left - 1, forKey: Self.looksLeftKey)
    }

    @concurrent func look(at chapters: [HonbakoKit.Chapter], of book: HonbakoKit.Manga, from source: HonbakoKit.Source?) async -> Findings {
        let shelf = keeper.shelf
        var findings = Findings()
        for chapter in chapters {
            let id = id(chapter, of: book)
            guard shelf.has(id), shelf.pages(of: id).count <= 1 else { continue }
            await ask(source, about: chapter, of: book, into: &findings)
        }
        return findings
    }

    private func ask(_ source: HonbakoKit.Source?, about chapter: HonbakoKit.Chapter, of book: HonbakoKit.Manga,
                     into findings: inout Findings) async {
        guard let source, let pages = try? await source.loadPages(manga: book, chapter: chapter) else { return findings.unasked += 1 }
        if pages.count > 1 { findings.missing.append(chapter) } else { findings.settled.append(chapter) }
    }

    private func sharedPictures(besides checked: Set<String>) async -> [(HonbakoKit.Manga, Findings)] {
        let root = keeper.shelf.root
        let found = await Task.detached { OnePageScan.onePageChapters(in: root) }.value
            .filter { !checked.contains($0.chapter.identifier.description) }
        let copies = Dictionary(grouping: found, by: \.digest).mapValues(\.count)
        var books: [(HonbakoKit.Manga, Findings)] = []
        for (_, entries) in Dictionary(grouping: found, by: \.chapter.identifier.mangaIdentifier) {
            let book = entries[0].chapter.manga
            var findings = Findings()
            let source = await findSource(book.sourceKey)
            for entry in entries {
                if copies[entry.digest, default: 0] > 1 { findings.missing.append(entry.chapter.chapter) }
                else { await ask(source, about: entry.chapter.chapter, of: book, into: &findings) }
            }
            books.append((book, findings))
        }
        return books
    }

    private func shelvedBooks(in kept: Set<String>) async -> [(HonbakoKit.Manga, [HonbakoKit.Chapter])] {
        await LibraryDatabase.ready().container.offMain { context in
            context.shelf.compactMap { entry in
                guard let book = entry.manga, kept.contains(OnePageScan.folder(of: book.identifier)) else { return nil }
                return (book.book(), context.book(book.identifier).chapters.map { $0.asGiven() })
            }
        }
    }

    private func saveAgain(_ chapters: [HonbakoKit.Chapter], of book: HonbakoKit.Manga) async {
        AppLog.note("Saving \(chapters.count) chapters of \(book.key) again that were missing pages")
        await keeper.replace(chapters, of: book)
    }

    private func id(_ chapter: HonbakoKit.Chapter, of book: HonbakoKit.Manga) -> ChapterIdentifier {
        ChapterIdentifier(sourceKey: book.sourceKey, mangaKey: book.key, chapterKey: chapter.key)
    }
}
