#if HONBAKO_APP
import HonbakoKit
import Foundation

actor JavaExtensionRunner: SourceProvider {
    let packageName: String
    let packageURL: URL?
    let packageSHA256: String?
    let source: JavaBridge.Source
    private var pageHeaders: [String: [String: String]] = [:]
    private var askingHeaders: [String: Task<JavaBridge.ImageRequest, Error>] = [:]
    private var pictureHabits = JavaExtensionPictureHabits()
    private var pictureRoutes = JavaExtensionPictureRoutes()
    private let notes: JavaExtensionNotes
    private lazy var keptHeaders = JavaExtensionPageHeaders(file: HonbakoKeptPageLists.headersFile(
        sourceKey: sourceKey, version: packageSHA256 ?? packageURL?.absoluteString ?? ""))

    nonisolated var offersListings: Bool { true }

    private static let pageKey = "java.page"
    private static let indexKey = "java.index"
    private static let imageKey = "java.image"

    init(packageName: String, packageURL: URL? = nil, packageSHA256: String? = nil, source: JavaBridge.Source,
         notes: JavaExtensionNotes = .shared) {
        self.packageName = packageName
        self.packageURL = packageURL
        self.packageSHA256 = packageSHA256
        self.source = source
        self.notes = notes
    }

    static func isPlainContext(_ context: PageContext, of url: URL) -> Bool {
        guard Set(context.keys).isSubset(of: [pageKey, indexKey, imageKey]), context[imageKey] == url.absoluteString else { return false }
        guard let page = context[pageKey], !page.isEmpty else { return true }
        return URL(string: page, relativeTo: url).map { HonbakoKeptPageLists.isPlain($0.absoluteURL) } ?? false
    }

    private var sourceKey: String { JavaExtensionSources.key(sourceID: source.id) }
    private var baseURL: URL? { source.baseUrl.flatMap(URL.init(string:)) }

    private func request(_ operation: String) -> JavaBridgeRequest {
        var request = JavaBridgeRequest(operation: operation, extensionPath: JavaExtensionLibrary.file(for: packageName).path)
        request.sourceId = source.id
        request.packageURL = packageURL
        request.packageSHA256 = packageSHA256
        return request
    }

    private func call<Result: Decodable>(_ request: JavaBridgeRequest) async throws -> Result {
        try await JavaExtensionRuntime.call(request, baseURL: baseURL)
    }

    func availableListings() async throws -> [HonbakoKit.Listing] {
        var listings: [HonbakoKit.Listing] = [.init(id: "popular", name: String(localized: "Popular"))]
        if source.supportsLatest { listings.append(.init(id: "latest", name: String(localized: "Latest"))) }
        return listings
    }

    func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
        var request = request(listing.id == "latest" && source.supportsLatest ? "latest" : "popular")
        request.listingPage = max(1, page)
        return try await cachedListing(request)
    }

    private func cachedListing(_ request: JavaBridgeRequest) async throws -> HonbakoKit.BookBatch {
        let key = [sourceKey, request.operation, request.query ?? "", String(request.listingPage ?? 1)]
            .joined(separator: "\u{1F}")
        let cacheable = request.operation != "latest"
        if cacheable, let cached = await JavaExtensionListingCache.shared.value(for: key) { return cached }
        let list: JavaBridge.MangaList = try await call(request)
        await notes.list(list.entries, from: sourceKey)
        let result = mangaPage(list)
        if cacheable, !result.entries.isEmpty { await JavaExtensionListingCache.shared.store(result, for: key) }
        return result
    }

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        let query = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !query.isEmpty else {
            return try await browseBooks(listing: .init(id: "popular", name: ""), page: page)
        }
        var request = request("search")
        request.query = query
        request.listingPage = max(1, page)
        return try await cachedListing(request)
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        guard needsDetails || needsChapters else { return manga }
        var request = request("update")
        request.manga = .init(url: manga.key, title: manga.title, memo: await notes.note(onManga: manga.key, from: sourceKey))
        request.details = needsDetails
        request.chapters = needsChapters
        let update: JavaBridge.MangaUpdate = try await call(request)
        await notes.keep(manga: update.manga.memo, chapters: needsChapters ? update.chapters : nil, of: manga.key, from: sourceKey)
        var result = needsDetails ? manga.filled(from: self.manga(update.manga)) : manga
        if needsChapters { result.chapters = update.chapters.map(chapter) }
        return result
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        try await notes.pages(ofChapter: chapter.key, of: manga.key, from: sourceKey) { note in
            try await self.pages(of: chapter, note: note)
        } askForChapters: {
            _ = try await self.refreshBook(manga: manga, needsDetails: false, needsChapters: true)
        }
    }

    private func pages(of chapter: HonbakoKit.Chapter, note: String?) async throws -> [HonbakoKit.Page] {
        var request = request("pages")
        request.chapter = Self.reference(to: chapter, note: note)
        let pages: JavaBridge.Pages = try await call(request)
        return pages.pages.compactMap { page in
            let imageURL = page.imageUrl ?? ""
            let shown = imageURL.isEmpty ? page.url : imageURL
            guard let url = shown.flatMap({ URL(string: $0, relativeTo: baseURL)?.absoluteURL }) else { return nil }
            return .init(.at(url, [
                Self.pageKey: page.url ?? "",
                Self.indexKey: String(page.index),
                Self.imageKey: imageURL,
            ]))
        }
    }

    func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest {
        let request = try await imageRequest(url: url, context: context)
        if JavaExtensionConfigStore.shared.current.blocksSite(request.url) {
            throw SourceError.message(JavaExtensionConfig.blockedSourceMessage)
        }
        return routed(request, context: context)
    }

    private func routed(_ plain: URLRequest, context: PageContext?) -> URLRequest {
        guard JavaExtensionRuntime.makesPictures, JavaExtensionPicture.of(plain) == nil,
              let context, let index = context[Self.indexKey].flatMap(Int.init),
              let address = plain.url?.absoluteString, address.hasPrefix("http"), let host = Self.imageHost(address) else { return plain }
        let route = pictureRoutes[host]
        guard route != .site else { return plain }
        var request = request("image")
        let given = context[Self.imageKey] ?? ""
        request.page = .init(index: index, url: context[Self.pageKey] ?? "", imageUrl: given.hasPrefix("http") ? given : address)
        return JavaExtensionPicture(request: request, baseURL: baseURL, urgency: JavaExtensionRuntime.urgency(of: "image"),
                                    triesSiteFirst: route == .unproven) { [weak self] outcome in
            if route == .unproven { await self?.learn(host, outcome, of: address) }
        }.carried(by: plain)
    }

    private func learn(_ host: String, _ outcome: JavaExtensionPictureRoutes.Outcome, of address: String) {
        pictureRoutes.note(host, outcome, of: address)
    }

    private func imageRequest(url: String, context: PageContext?) async throws -> URLRequest {
        guard let context, let index = context[Self.indexKey].flatMap(Int.init) else {
            return Self.urlRequest(url: url, headers: source.headers ?? [:])
        }
        let imageURL = context[Self.imageKey] ?? ""
        let isAbsolute = imageURL.hasPrefix("https://") || imageURL.hasPrefix("http://")
        let host = isAbsolute ? Self.imageHost(imageURL) : nil
        if isAbsolute, let picture = pictureRequest(imageURL, page: context[Self.pageKey] ?? "", index: index) { return picture }
        if let host, let headers = pageHeaders[host] {
            return Self.urlRequest(url: imageURL, headers: headers)
        }
        if let host, let headers = keptHeaders.headers(for: host), let picture = URL(string: imageURL),
           HonbakoKeptPageLists.holdsPicture(at: picture) {
            return Self.urlRequest(url: imageURL, headers: headers)
        }
        if let host, let asking = askingHeaders[host], (try? await asking.value) != nil, let headers = pageHeaders[host] {
            return Self.urlRequest(url: imageURL, headers: headers)
        }
        var request = request("imageRequest")
        request.page = .init(index: index, url: context[Self.pageKey] ?? "", imageUrl: imageURL.isEmpty ? nil : imageURL)
        let ask = Task { [request] () async throws -> JavaBridge.ImageRequest in
            let image: JavaBridge.ImageRequest = try await self.call(request)
            if let host, image.url == imageURL {
                self.pageHeaders[host] = image.headers
                if !Choices.readsInPrivate.value { self.keptHeaders.keep(image.headers, for: host) }
            }
            return image
        }
        if let host, askingHeaders[host] == nil { askingHeaders[host] = ask }
        defer { if let host, askingHeaders[host] == ask { askingHeaders[host] = nil } }
        let image = try await withTaskCancellationHandler { try await ask.value } onCancel: { ask.cancel() }
        if imageURL.isEmpty, let picture = pictureRequest(image.url, page: context[Self.pageKey] ?? "", index: index) { return picture }
        return Self.urlRequest(url: image.url, headers: image.headers)
    }

    private func pictureRequest(_ address: String, page: String, index: Int) -> URLRequest? {
        guard JavaExtensionRuntime.makesPictures, JavaExtensionPicture.note(on: address) != nil,
              pictureHabits.goesThroughExtension(address) else { return nil }
        JavaExtensionPicture.forgetIfKeptBefore(address)
        var request = request("image")
        request.page = .init(index: index, url: page, imageUrl: address)
        return JavaExtensionPicture(request: request, baseURL: baseURL, urgency: JavaExtensionRuntime.urgency(of: "image")) { [weak self] outcome in
            await self?.learn(address, asSent: outcome == .site)
        }.urlRequest(for: address)
    }

    private func learn(_ address: String, asSent: Bool) { pictureHabits.note(address, asSent: asSent) }

    func siteAddress() async throws -> URL? { baseURL }

    static func imageHost(_ url: String) -> String? {
        URL(string: url)?.host()?.lowercased()
    }

    static func urlRequest(url: String, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: url) ?? URL(string: "about:blank")!)
        for (name, value) in headers where name.caseInsensitiveCompare("Host") != .orderedSame {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    private func mangaPage(_ list: JavaBridge.MangaList) -> HonbakoKit.BookBatch {
        .init(entries: list.entries.map(manga), hasNextPage: list.hasNextPage)
    }

    private func manga(_ value: JavaBridge.Manga) -> HonbakoKit.Manga {
        .init(
            sourceKey: sourceKey,
            key: value.url,
            title: value.title,
            description: value.description,
            cover: value.cover.flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteString },
            authors: Self.names(value.author),
            artists: Self.names(value.artist),
            tags: Self.names(value.genre),
            url: URL(string: value.url, relativeTo: baseURL)?.absoluteURL,
            status: Self.status(value.status)
        )
    }

    static func reference(to chapter: HonbakoKit.Chapter, note: String?) -> JavaBridgeRequest.ChapterReference {
        .init(
            url: chapter.key,
            name: chapter.title ?? "",
            number: chapter.chapterNumber,
            uploadedAt: chapter.dateUploaded.flatMap { Int64(exactly: ($0.timeIntervalSince1970 * 1000).rounded()) },
            scanlator: chapter.scanlators?.first,
            memo: note
        )
    }

    private func chapter(_ value: JavaBridge.Chapter) -> HonbakoKit.Chapter {
        .init(
            key: value.url,
            chapterNumber: value.number.flatMap { $0 >= 0 ? $0 : nil },
            title: value.name.isEmpty ? nil : value.name,
            scanlators: value.scanlator.flatMap { $0.isEmpty ? nil : [$0] },
            url: URL(string: value.url, relativeTo: baseURL)?.absoluteURL,
            dateUploaded: value.uploadedAt.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0) / 1000) : nil }
        )
    }

    private static func names(_ text: String?) -> [String]? {
        let names = text?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return names?.isEmpty == false ? names : nil
    }

    private static func status(_ code: Int?) -> HonbakoKit.PublishingStatus {
        switch code {
            case 1: .ongoing
            case 2, 4: .completed
            case 5: .cancelled
            case 6: .hiatus
            default: .unknown
        }
    }
}

actor JavaExtensionListingCache {
    static let shared = JavaExtensionListingCache()
    private var cache = HonbakoTimedCache<HonbakoKit.BookBatch>(lifetime: 5 * 60, capacity: 100)

    func value(for key: String) -> HonbakoKit.BookBatch? { cache.value(for: key) }
    func store(_ result: HonbakoKit.BookBatch, for key: String) { cache.store(result, for: key) }
}
#endif
