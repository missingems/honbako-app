import HonbakoKit
import Foundation

struct SuwayomiExtensionSourceInfo: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let displayName: String
    let lang: String
    let isNsfw: Bool
    let packageLang: String?
}

enum SuwayomiExtensionSources {
    static func key(server: String, sourceID: String) -> String { "\(server).src.\(sourceID)" }

    static func isExtensionKey(_ key: String) -> Bool {
        key.hasPrefix("\(SuwayomiSource.sourceKeyPrefix).") && key.contains(".src.")
    }

    static func parts(of key: String) -> (server: String, sourceID: String)? {
        guard isExtensionKey(key), let range = key.range(of: ".src.", options: .backwards) else { return nil }
        let sourceID = String(key[range.upperBound...])
        return sourceID.isEmpty ? nil : (String(key[..<range.lowerBound]), sourceID)
    }

    private static func cacheKey(server: String) -> String { "\(server).extensionSources" }
    private static func removedKey(server: String) -> String { "\(server).removedExtensionSources" }

    static func removed(server: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: removedKey(server: server)) ?? [])
    }

    static func remove(sourceID: String, server: String, defaults: UserDefaults = .standard) {
        var removed = removed(server: server, defaults: defaults)
        removed.insert(sourceID)
        defaults.set(removed.sorted(), forKey: removedKey(server: server))
        store(cached(server: server, defaults: defaults), server: server, defaults: defaults)
    }

    static func cached(server: String, defaults: UserDefaults = .standard) -> [SuwayomiExtensionSourceInfo] {
        defaults.data(forKey: cacheKey(server: server))
            .flatMap { try? JSONDecoder().decode([SuwayomiExtensionSourceInfo].self, from: $0) } ?? []
    }

    static func store(_ infos: [SuwayomiExtensionSourceInfo], server: String, defaults: UserDefaults = .standard) {
        let removed = removed(server: server, defaults: defaults)
        let infos = infos.filter { !removed.contains($0.id) }
        if infos.isEmpty {
            defaults.removeObject(forKey: cacheKey(server: server))
        } else if let data = try? JSONEncoder().encode(infos) {
            defaults.set(data, forKey: cacheKey(server: server))
        }
    }

    static func fetch(server: String) async throws -> [SuwayomiExtensionSourceInfo] {
        let question = SuwayomiServer.Question("""
            query ExtensionSources {
              sources { nodes { id name displayName lang isNsfw extension { lang } } }
            }
            """)
        let infos = try await SuwayomiServer(server).ask(question) { said, _ in
            try said.sources.nodes.needs(\.list).filter { $0.id != "0" }.map {
                try SuwayomiExtensionSourceInfo(id: $0.needs(\.id.text), name: $0.needs(\.name.text), displayName: $0.needs(\.displayName.text),
                                                lang: $0.needs(\.lang.text), isNsfw: $0.needs(\.isNsfw.flag), packageLang: $0.extension.lang.text)
            }
        }
        return visible(infos, preferredLanguages: Locale.preferredLanguages)
    }

    static func visible(_ infos: [SuwayomiExtensionSourceInfo], preferredLanguages: [String]) -> [SuwayomiExtensionSourceInfo] {
        func base(_ code: String) -> String {
            String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
        }
        let isMulti: (SuwayomiExtensionSourceInfo) -> Bool = { $0.packageLang == "all" }
        var read = Set(preferredLanguages.map(base)).union(["en", "all", "multi"])
        read.formUnion(infos.filter { !isMulti($0) }.map { base($0.lang) })
        return infos
            .filter { !isMulti($0) || read.contains(base($0.lang)) }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }
}

extension HonbakoKit.Source {
    static func suwayomiExtension(server: String, info: SuwayomiExtensionSourceInfo) -> HonbakoKit.Source {
        .init(
            key: SuwayomiExtensionSources.key(server: server, sourceID: info.id),
            name: info.displayName,
            version: 1,
            languages: [info.lang == "all" ? "multi" : info.lang],
            contentRating: info.isNsfw ? .containsNsfw : .safe,
            provider: SuwayomiExtensionSource(server: server, sourceID: info.id)
        )
    }
}

actor SuwayomiExtensionSource: SourceProvider {
    private let server: SuwayomiServer, sourceID: String
    private var key: String { SuwayomiExtensionSources.key(server: server.account.key, sourceID: sourceID) }

    nonisolated var offersListings: Bool { true }

    init(server: String, sourceID: String) { (self.server, self.sourceID) = (SuwayomiServer(server), sourceID) }

    func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch {
        guard let words = query?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return try await books("POPULAR", page) }
        return try await books("SEARCH", page, matching: words)
    }

    func availableListings() async throws -> [Listing] {
        [.init(id: "popular", name: String(localized: "Popular")), .init(id: "latest", name: String(localized: "Latest"))]
    }

    func browseBooks(listing: Listing, page: Int) async throws -> BookBatch {
        try await books(listing.id == "latest" ? "LATEST" : "POPULAR", page)
    }

    private func books(_ list: String, _ page: Int, matching words: String? = nil) async throws -> BookBatch {
        var about: [String: JSON] = ["source": .text(sourceID), "type": .text(list), "page": .int(max(1, page))]
        about["query"] = words.map(JSON.text)
        let question = SuwayomiServer.Question("""
            mutation FetchSourceManga($source: LongString!, $type: FetchSourceMangaType!, $page: Int!, $query: String) {
              fetchSourceManga(input: {source: $source, type: $type, page: $page, query: $query}) {
                hasNextPage
                mangas { id title thumbnailUrl author artist url realUrl }
              }
            }
            """, about: .fields(about))
        return try await server.ask(question) { [key] said, address in
            let found = said.fetchSourceManga
            return try .init(entries: found.mangas.needs(\.list).compactMap { SuwayomiAnswers.book($0, of: key, at: address) },
                             hasNextPage: found.needs(\.hasNextPage.flag))
        }
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        guard let id = Int(manga.key) else { throw SourceError.message("error.invalidItem") }
        var manga = manga
        if needsDetails {
            let details = try await server.ask(.init("""
                mutation FetchManga($id: Int!) {
                  fetchManga(input: {id: $id}) {
                    manga { artist author description id status thumbnailUrl title url genre realUrl }
                  }
                }
                """, about: ["id": .int(id)])) { [key] said, address in
                guard case .fields = said.fetchManga.manga else { throw JSON.Missing(what: "manga") }
                return SuwayomiAnswers.book(said.fetchManga.manga, of: key, at: address)
            }
            if let details { manga = manga.filled(from: details) }
        }
        if needsChapters {
            manga.chapters = try await server.ask(.init("""
                mutation FetchChapters($mangaId: Int!) {
                  fetchChapters(input: {mangaId: $mangaId}) {
                    chapters { id url chapterNumber name uploadDate scanlator sourceOrder mangaId }
                  }
                }
                """, about: ["mangaId": .int(id)])) { said, address in
                try said.fetchChapters.chapters.needs(\.list).sorted { $0.sourceOrder.int ?? 0 > $1.sourceOrder.int ?? 0 }
                    .map { try SuwayomiAnswers.chapter($0, at: address) }
            }
        }
        return manga
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { try await server.pages(of: chapter.key) }
    func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest { try server.picture(url) }
}
