import HonbakoKit
import Combine
import Foundation
import Network
import Nuke
import os
import UIKit

@MainActor
final class HonbakoCoverArtworkLoader {
    typealias Loader = @MainActor @Sendable (HonbakoBook) async -> Void
    static let shared = HonbakoCoverArtworkLoader()

    static let batchPreparedNotification = Notification.Name("Honbako.CoverArtworkBatchPrepared")
    static let coverReplacedNotification = Notification.Name("Honbako.CoverReplaced")
    static let askAgainNotification = Notification.Name("Honbako.CoversWorthAskingAgain")
    static let versionsKey = "Honbako.CoverSourceVersions"
    nonisolated private static let width: CGFloat = 640

    fileprivate struct Key: Hashable, Sendable {
        let id: MangaIdentifier
        let cover: URL?
        let volume: String?
        let version: Int
        let preferences: Int
        let generation: Int
        let variant = "original-640-material-v6"

        init(book: HonbakoBook, version: Int, preferences: Int, generation: Int) {
            id = book.id
            cover = book.coverURL
            volume = book.coverVolume.map { "\($0.key)|\($0.thumbnail ?? "")" }
            self.version = book.coverURL.map(HonbakoCoverArtworkLoader.isLocal) == true ? 0 : version
            self.preferences = preferences
            self.generation = generation
        }
    }

    fileprivate struct LoadedCover: @unchecked Sendable {
        let key: Key
        let image: UIImage
        let generation: Int
    }

    struct KeptCover: @unchecked Sendable {
        fileprivate let book: HonbakoBook
        fileprivate let key: Key
        fileprivate let request: ImageRequest
        let image: UIImage
    }

    struct PreparedBatch {
        fileprivate let entries: [MangaIdentifier: LoadedCover]
    }

    private struct Job: Sendable {
        let book: HonbakoBook
        let generation: Int
        let preferences: Int
        let ticket = UUID()
    }

    @MainActor
    private final class Cohort {
        var jobs: [MangaIdentifier: Job] = [:]
        var order: [MangaIdentifier] = []
        var queue: [MangaIdentifier] = []
        var running: [MangaIdentifier: UUID] = [:]
        var finished: Set<MangaIdentifier> = []
        var images: [MangaIdentifier: LoadedCover] = [:]
        var leases: [UUID: Set<MangaIdentifier>] = [:]
        var visible: Set<MangaIdentifier> = []
        var waiters: [UUID: (books: Set<MangaIdentifier>, completion: HonbakoCoverBatchCompletion)] = [:]
        var tasks: [UUID: Task<Void, Never>] = [:]
        var watchdog: Task<Void, Never>?
    }

    private final class CacheKey: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? CacheKey)?.key == key }
    }

    private struct RequestEntry {
        let request: ImageRequest
        let source: HonbakoKit.Source?
        let stored: Date
        let artwork: String?
        var isKept = false

        func isMade(by source: HonbakoKit.Source?) -> Bool { !isKept && self.source === source }
    }

    private let concurrency: Int
    private let timeout: Duration
    private let loader: Loader?
    private let ownPipeline: ImagePipeline?
    private let defaults: UserDefaults
    var pipeline: ImagePipeline { ownPipeline ?? .shared }
    private var volumes: (base: ImagePipeline, pipeline: ImagePipeline)?
    private var requests: [Key: RequestEntry] = [:]
    private var placeholders: [Key: (until: Date, source: ObjectIdentifier?)] = [:]
    private var resolvedSources: [String: HonbakoKit.Source] = [:]
    private var sourceGenerations: [String: Int] = [:]
    private var keptVersions: [String: Int]
    private var unreadable: Set<String> = []
    private var observer: AnyCancellable?
    private var memoryObserver: AnyCancellable?
    private var preferencesObserver: AnyCancellable?
    private var returnObserver: AnyCancellable?
    private var preferenceFingerprints: [String: Int] = [:]
    private var checksPreferences = false
    private var settings: [String: Any]?
    private let decodedCovers = NSCache<CacheKey, UIImage>()
    private var arrivals: [MangaIdentifier: [UUID: CheckedContinuation<Void, Never>]] = [:]
    private var cohort: Cohort?
    private var imageTasks: [ImageTask: Key] = [:]
    private var cancelledImageTasks: Set<ImageTask> = []
    private let cohortLimit = 64
    private var coming: [HonbakoBook] = []
    private var ahead: [MangaIdentifier: Task<Void, Never>] = [:]
    private var missedAhead: Set<Key> = []
    private let siteRenewal: Renewal
    private var aging: [Look: [HonbakoBook]] = [:]
    private var agingSeen: Set<MangaIdentifier> = []
    private var leftInPeace: Set<String> = []
    private var looking: [Look: Task<Void, Never>] = [:]
    private lazy var network: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isConnected = path.status == .satisfied
            Task { @MainActor [weak self] in self?.connectionChanged(isConnected) }
        }
        monitor.start(queue: .global(qos: .utility))
        return monitor
    }()
    private var isConnected = true

    init(concurrency: Int = 4, timeout: Duration = .seconds(4), pipeline: ImagePipeline? = nil,
         defaults: UserDefaults = .standard, siteRenewal: Renewal = .site, loader: Loader? = nil) {
        self.concurrency = max(1, concurrency)
        self.timeout = timeout
        self.siteRenewal = siteRenewal
        self.loader = loader
        ownPipeline = pipeline
        self.defaults = defaults
        keptVersions = defaults.dictionary(forKey: Self.versionsKey) as? [String: Int] ?? [:]
        decodedCovers.totalCostLimit = min(192 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory / 32))
        decodedCovers.countLimit = 256
        memoryObserver = NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.releaseDecodedCoversForMemoryPressure() }
            }
        preferencesObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.checkPreferencesSoon() }
            }
        returnObserver = NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { _ in NotificationCenter.default.post(name: Self.askAgainNotification, object: nil) }
        observer = NotificationCenter.default.publisher(for: .sourceLeft).sink { [weak self] notification in
            guard let sourceKey = notification.object as? String else { return }
            Task { @MainActor [weak self] in
                self?.remove(sourceKey: sourceKey)
                self?.keepVersion(nil, for: sourceKey)
            }
        }
    }

    func releaseDecodedCoversForMemoryPressure() {
        decodedCovers.removeAllObjects()
    }

    func cachedCover(for book: HonbakoBook) -> UIImage? {
        rawCachedCover(for: book)?.image
    }

    private func rawCachedCover(for book: HonbakoBook) -> LoadedCover? {
        let key = key(for: book)
        let image: UIImage
        if let retained = decodedCovers.object(forKey: CacheKey(key)) { image = retained }
        else {
            guard let request = requests[key]?.request,
                  let cached = pipeline.cache.cachedImage(for: request, caches: [.memory])?.image else { return nil }
            image = cached
            retainDecodedCover(image, for: key)
        }
        return LoadedCover(key: key, image: image, generation: sourceGenerations[book.sourceKey, default: 0])
    }

    func usesPreparedPlaceholder(for book: HonbakoBook) -> Bool {
        cohort?.jobs[book.id] != nil || usesFailurePlaceholder(for: book)
    }

    private func usesFailurePlaceholder(for book: HonbakoBook) -> Bool {
        guard let failure = placeholders[key(for: book)] else { return false }
        return failure.until > .now && failure.source == currentSource(for: book.sourceKey).map(ObjectIdentifier.init)
    }

    func prepare(_ books: [HonbakoBook], timeout: Duration? = nil) async {
        guard !Task.isCancelled, !books.isEmpty else { return }
        let missing = Self.distinct(books, limit: cohortLimit) {
            cachedCover(for: $0) == nil && !usesFailurePlaceholder(for: $0)
        }
        guard !missing.isEmpty else { return }
        let ready = timeout == nil ? nil : await onDevice(missing)
        guard !Task.isCancelled else { return }
        let ordered = ready.map { ready in
            missing.filter { ready.contains($0.id) } + missing.filter { !ready.contains($0.id) }
        } ?? missing
        let lease = UUID()
        let batch = enqueue(ordered, lease: lease)
        let completion = HonbakoCoverBatchCompletion()
        await withTaskCancellationHandler {
            let awaited = ready ?? Set(missing.map(\.id))
            guard !awaited.isEmpty else { return }
            batch.waiters[lease] = (awaited, completion)
            releaseWaiters(of: batch)
            let deadline = Task { @MainActor [timeout = timeout ?? self.timeout] in
                do { try await Task.sleep(for: timeout); completion.finish() }
                catch { }
            }
            await completion.wait()
            deadline.cancel()
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel(lease: lease, in: batch)
                completion.finish()
            }
        }
        batch.waiters[lease] = nil
        if Task.isCancelled { cancel(lease: lease, in: batch) }
    }

    private static func distinct(_ books: [HonbakoBook], limit: Int, where isWanted: (HonbakoBook) -> Bool) -> [HonbakoBook] {
        var seen: Set<MangaIdentifier> = [], found: [HonbakoBook] = []
        for book in books where found.count < limit && book.coverURL != nil && seen.insert(book.id).inserted && isWanted(book) {
            found.append(book)
        }
        return found
    }

    private func releaseWaiters(of batch: Cohort) {
        for (lease, waiter) in batch.waiters
        where cohort !== batch || waiter.books.allSatisfy({ batch.finished.contains($0) || batch.jobs[$0] == nil }) {
            waiter.completion.finish()
            batch.waiters[lease] = nil
        }
    }

    private func onDevice(_ books: [HonbakoBook]) async -> Set<MangaIdentifier> {
        var found: Set<MangaIdentifier> = []
        var named: [(book: MangaIdentifier, artwork: String)] = []
        for book in books {
            guard let url = book.coverURL else { continue }
            if Self.isLocal(url) {
                found.insert(book.id)
            } else if let version = currentSource(for: book.sourceKey)?.version ?? keptVersions[book.sourceKey] {
                let artwork = Self.diskIdentity(sourceKey: book.sourceKey, version: version, url: Self.worn(by: book) ?? url)
                if !unreadable.contains(artwork) { named.append((book.id, artwork)) }
            }
        }
        return found.union(await Self.onDisk(named, in: pipeline))
    }

    nonisolated private static func worn(by book: HonbakoBook) -> URL? {
        book.coverVolume?.thumbnail.flatMap(URL.init(string:))
    }

    nonisolated private static func onDisk(_ named: [(book: MangaIdentifier, artwork: String)],
                                           in pipeline: ImagePipeline) async -> Set<MangaIdentifier> {
        Set(named.filter { pipeline.cache.containsData(for: keptRequest($0.artwork)) }.map(\.book))
    }

    func loadCover(for book: HonbakoBook, source providedSource: HonbakoKit.Source? = nil) async -> UIImage? {
        await loadCoverEntry(for: book, source: providedSource)?.image
    }

    func loadDisplayCover(for book: HonbakoBook, source: HonbakoKit.Source?) async -> UIImage? {
        if let volume = book.coverVolume {
            if let cover = await displayCover(of: volume, in: book, source: source) ?? cachedCover(for: book) { return cover }
        }
        guard let url = book.coverURL else { return nil }
        return await displayCover(at: url, sourceKey: book.sourceKey, source: source)
    }

    nonisolated private static let displayWidth = 2048

    private func displayCover(of volume: HonbakoKit.Chapter, in book: HonbakoBook, source: HonbakoKit.Source?) async -> UIImage? {
        if book.sourceKey == FilesSource.key {
            return await HonbakoVolumeCoverStore.shared.displayCover(of: volume, in: book.manga, maximumPixelSize: Self.displayWidth)
        }
        guard let url = Self.worn(by: book) else { return nil }
        return await displayCover(at: url, sourceKey: book.sourceKey, source: source)
    }

    private func displayCover(at url: URL, sourceKey: String, source: HonbakoKit.Source?) async -> UIImage? {
        guard !Task.isCancelled, let request = await Self.urlRequest(for: url, source: source), !Task.isCancelled else { return nil }
        let task = pipeline.imageTask(with: artworkRequest(request, sourceKey: sourceKey, source: source, width: CGFloat(Self.displayWidth)))
        let image = await withTaskCancellationHandler {
            try? await task.image
        } onCancel: { task.cancel() }
        return Task.isCancelled ? nil : image
    }

    nonisolated static func isLocal(_ url: URL) -> Bool { url.isFileURL || url.documentsFile() != nil }

    nonisolated static func diskIdentity(sourceKey: String, version: Int, url: URL) -> String {
        "Honbako.cover|\(sourceKey)|\(version)|\(url.absoluteString)"
    }

    nonisolated static func told(_ request: URLRequest, apartFor sourceKey: String) -> URLRequest {
        guard let url = request.url, !url.isFileURL,
              request.value(forHTTPHeaderField: "Authorization") != nil || !permitsUnconfiguredSourceCover(url),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return request }
        parts.fragment = sourceKey
        var request = request
        request.url = parts.url ?? url
        return request
    }

    private static func urlRequest(for url: URL, source: HonbakoKit.Source?) async -> URLRequest? {
        if isLocal(url) { return (url.isFileURL ? url : url.documentsFile()).map { URLRequest(url: $0) } }
        guard let source else { return URLRequest(url: url) }
        return await source.imageRequest(for: url, context: nil)
    }

    nonisolated private static func thumbnail(width: CGFloat) -> ImageRequest.ThumbnailOptions {
        .init(size: CGSize(width: width, height: 1), unit: .pixels, contentMode: .aspectFill)
    }

    private func version(of source: HonbakoKit.Source?, for sourceKey: String) -> Int {
        source?.version ?? keptVersions[sourceKey] ?? 0
    }

    private func artworkRequest(_ urlRequest: URLRequest, sourceKey: String, source: HonbakoKit.Source?,
                                width: CGFloat) -> ImageRequest {
        Self.artworkRequest(urlRequest, sourceKey: sourceKey, version: version(of: source, for: sourceKey), width: width)
    }

    nonisolated private static func artworkRequest(_ urlRequest: URLRequest, sourceKey: String, version: Int,
                                                   width: CGFloat) -> ImageRequest {
        var request = ImageRequest(urlRequest: told(urlRequest, apartFor: sourceKey))
        request.thumbnail = thumbnail(width: width)
        if let url = urlRequest.url, !url.isFileURL {
            request.imageID = diskIdentity(sourceKey: sourceKey, version: version, url: url)
        }
        return request
    }

    nonisolated private static func printed(_ request: ImageRequest, key: Key) -> ImageRequest {
        var request = request
        request.processors.append(HonbakoCoverMaterialProcessor(scope: key.hashValue))
        return request
    }

    func coverRequest(for book: HonbakoBook, source providedSource: HonbakoKit.Source? = nil) async -> ImageRequest? {
        guard let url = book.coverURL, !Task.isCancelled else { return nil }
        let generation = sourceGenerations[book.sourceKey, default: 0]
        let isLocal = Self.isLocal(url)
        var source = isLocal ? nil : providedSource ?? currentSource(for: book.sourceKey)
        if source == nil, !isLocal {
            if let kept = await keptCoverRequest(for: book, url: url) { return kept }
            source = await SourceList.shared.source(book.sourceKey)
        }
        guard !Task.isCancelled, generation == sourceGenerations[book.sourceKey, default: 0],
              source != nil || isLocal || Self.permitsUnconfiguredSourceCover(url) else { return nil }
        if let source { resolvedSources[book.sourceKey] = source }
        let key = key(for: book, source: source)
        if let existing = requests[key], existing.isMade(by: source) { return existing.request }
        guard let urlRequest = await Self.urlRequest(for: url, source: source), !Task.isCancelled,
              generation == sourceGenerations[book.sourceKey, default: 0] else { return nil }
        if let existing = requests[key], existing.isMade(by: source) { return existing.request }
        var request = Self.printed(artworkRequest(urlRequest, sourceKey: book.sourceKey, source: source, width: Self.width), key: key)
        let artwork = request.imageID
        if let volume = book.coverVolume {
            request = Self.volumeCoverRequest(volume, manga: book.manga, source: source, id: "Honbako.volume-cover.\(key.hashValue)",
                                              series: request, pipeline: pipeline)
        }
        for previous in requests.keys where previous.id == key.id && previous.volume == key.volume && previous != key {
            decodedCovers.removeObject(forKey: CacheKey(previous))
            requests[previous] = nil
        }
        requests[key] = RequestEntry(request: request, source: source, stored: .now, artwork: artwork)
        if !isLocal {
            keepVersion(key.version, for: book.sourceKey)
            renewLater(book)
        }
        trim()
        return request
    }

    nonisolated private static func keptRequest(_ artwork: String) -> ImageRequest {
        ImageRequest(id: artwork, data: { throw URLError(.resourceUnavailable) }, userInfo: [.isKeptCover: true])
    }

    nonisolated static func isKept(_ request: ImageRequest) -> Bool { request.userInfo[.isKeptCover] as? Bool == true }

    private func keptCoverRequest(for book: HonbakoBook, url: URL) async -> ImageRequest? {
        guard let version = keptVersions[book.sourceKey] else { return nil }
        let artwork = Self.keptArtwork(of: book, url: url, version: version)
        guard !unreadable.contains(artwork),
              await !Self.onDisk([(book.id, artwork)], in: pipeline).isEmpty,
              !Task.isCancelled, currentSource(for: book.sourceKey) == nil, keptVersions[book.sourceKey] == version
        else { return nil }
        let key = key(for: book)
        if let existing = requests[key], existing.isKept { return existing.request }
        let request = Self.keptCoverRequest(artwork, of: book, key: key)
        requests[key] = RequestEntry(request: request, source: nil, stored: .now, artwork: artwork, isKept: true)
        renewLater(book)
        return request
    }

    nonisolated private static func keptArtwork(of book: HonbakoBook, url: URL, version: Int) -> String {
        diskIdentity(sourceKey: book.sourceKey, version: version, url: worn(by: book) ?? url)
    }

    nonisolated private static func keptCoverRequest(_ artwork: String, of book: HonbakoBook, key: Key) -> ImageRequest {
        var request = keptRequest(artwork)
        request.thumbnail = thumbnail(width: worn(by: book) == nil ? width : CGFloat(HonbakoVolumeCoverStore.maximumPixelSize))
        request.processors = [HonbakoCoverMaterialProcessor(scope: key.hashValue)]
        return request
    }

    nonisolated static func keptCovers(for books: [HonbakoBook], defaults: UserDefaults = .standard,
                                       pipeline: ImagePipeline = .shared) -> [KeptCover] {
        let versions = defaults.dictionary(forKey: versionsKey) as? [String: Int] ?? [:]
        let settings = UserDefaults.standard.dictionaryRepresentation()
        var preferences: [String: Int] = [:]
        let wanted = books.compactMap { book -> (book: HonbakoBook, key: Key, request: ImageRequest)? in
            guard let url = book.coverURL else { return nil }
            let known = preferences[book.sourceKey] ?? HonbakoSearchSourcePreferences.fingerprint(sourceKey: book.sourceKey, in: settings)
            preferences[book.sourceKey] = known
            let key = Key(book: book, version: versions[book.sourceKey] ?? 0, preferences: known, generation: 0)
            if isLocal(url) {
                guard book.coverVolume == nil, let file = url.isFileURL ? url : url.documentsFile() else { return nil }
                return (book, key, printed(artworkRequest(URLRequest(url: file), sourceKey: book.sourceKey, version: 0, width: width), key: key))
            }
            guard let version = versions[book.sourceKey] else { return nil }
            return (book, key, keptCoverRequest(keptArtwork(of: book, url: url, version: version), of: book, key: key))
        }
        let covers = OSAllocatedUnfairLock(initialState: [KeptCover?](repeating: nil, count: wanted.count))
        DispatchQueue.concurrentPerform(iterations: wanted.count) { index in
            let (book, key, request) = wanted[index]
            guard let image = image(of: request, pipeline: pipeline) else { return }
            covers.withLock { $0[index] = KeptCover(book: book, key: key, request: request, image: image) }
        }
        return covers.withLock { $0.compactMap(\.self) }
    }

    nonisolated private static func image(of request: ImageRequest, pipeline: ImagePipeline) -> UIImage? {
        let data = if isKept(request), let artwork = request.imageID {
            pipeline.cache.cachedData(for: keptRequest(artwork))
        } else {
            request.url.flatMap { try? Data(contentsOf: $0) }
        }
        guard let data, let decoded = try? ImageDecoders.Default(context: .init(request: request, data: data))?.decode(data).image
        else { return nil }
        return request.processors.reduce(decoded) { image, processor in image.flatMap(processor.process) }
    }

    func adopt(_ covers: [KeptCover]) {
        for cover in covers where key(for: cover.book) == cover.key && requests[cover.key] == nil {
            let isKept = Self.isKept(cover.request)
            requests[cover.key] = RequestEntry(request: cover.request, source: nil, stored: .now, artwork: cover.request.imageID, isKept: isKept)
            retainDecodedCover(cover.image, for: cover.key)
            if isKept { renewLater(cover.book) }
        }
    }

    private func keepVersion(_ version: Int?, for sourceKey: String) {
        guard keptVersions[sourceKey] != version else { return }
        keptVersions = defaults.dictionary(forKey: Self.versionsKey) as? [String: Int] ?? [:]
        keptVersions[sourceKey] = version
        defaults.set(keptVersions, forKey: Self.versionsKey)
    }

    private static func volumeCoverRequest(_ volume: HonbakoKit.Chapter, manga: HonbakoKit.Manga, source: HonbakoKit.Source?,
                                           id: String, series: ImageRequest, pipeline: ImagePipeline) -> ImageRequest {
        ImageRequest(id: id, image: {
            if let image = await HonbakoVolumeCoverStore.shared.artwork(for: volume, manga: manga, source: source, pipeline: pipeline)?.image {
                return ImageContainer(image: image)
            }
            return ImageContainer(image: try await pipeline.image(for: series))
        }, userInfo: series.userInfo.merging([.waitsForAnother: true]) { _, new in new })
    }

    func pipeline(for request: ImageRequest) -> ImagePipeline {
        let base = pipeline
        guard request.userInfo[.waitsForAnother] as? Bool == true else { return base }
        if let volumes, volumes.base === base { return volumes.pipeline }
        var configuration = base.configuration
        configuration.dataLoadingQueue = TaskQueue(maxConcurrentOperationCount: base.configuration.dataLoadingQueue.maxConcurrentOperationCount)
        configuration.dataCache = nil
        let own = ImagePipeline(configuration: configuration)
        volumes = (base, own)
        return own
    }

    func retainVisibleCover(_ image: UIImage, for book: HonbakoBook, request: ImageRequest) {
        let key = key(for: book)
        guard requests[key]?.request.imageID == request.imageID else { return }
        retainDecodedCover(image, for: key)
        placeholders[key] = nil
        missedAhead.remove(key)
    }

    private func retainDecodedCover(_ image: UIImage, for key: Key) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height }
            ?? Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        decodedCovers.setObject(image, forKey: CacheKey(key), cost: cost)
        arrivals.removeValue(forKey: key.id)?.values.forEach { $0.resume() }
    }

    func arrivingCover(for book: HonbakoBook) async -> UIImage? {
        while !Task.isCancelled {
            if let cover = cachedCover(for: book) { return cover }
            let ticket = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { arrivals[book.id, default: [:]][ticket] = $0 }
            } onCancel: {
                Task { @MainActor [weak self] in self?.arrivals[book.id]?.removeValue(forKey: ticket)?.resume() }
            }
        }
        return nil
    }

    func connectionChanged(_ isConnected: Bool) {
        defer { self.isConnected = isConnected }
        guard isConnected, !self.isConnected else { return }
        placeholders = [:]
        missedAhead = []
        NotificationCenter.default.post(name: Self.askAgainNotification, object: nil)
    }

    func recordVisibleFailure(for book: HonbakoBook) {
        _ = network
        placeholders[key(for: book)] = (.now.addingTimeInterval(10), currentSource(for: book.sourceKey).map(ObjectIdentifier.init))
    }

    func isInFailureCooldown(for book: HonbakoBook) -> Bool { usesFailurePlaceholder(for: book) }

    func coverFailed(for book: HonbakoBook, request: ImageRequest) -> Bool {
        if Self.isKept(request), let artwork = request.imageID {
            unreadable.insert(artwork)
            let key = key(for: book)
            if requests[key]?.isKept == true { requests[key] = nil }
            return false
        }
        recordVisibleFailure(for: book)
        return true
    }

    private func loadCoverEntry(for book: HonbakoBook, source providedSource: HonbakoKit.Source? = nil,
                                isAhead: Bool = false) async -> LoadedCover? {
        guard var request = await coverRequest(for: book, source: providedSource) else { return nil }
        let generation = sourceGenerations[book.sourceKey, default: 0]
        let key = key(for: book)
        if let cached = rawCachedCover(for: book) { return cached }
        if usesFailurePlaceholder(for: book) { return nil }
        guard !Task.isCancelled else { return nil }
        request.priority = isAhead ? .low : .normal
        let imageTask = pipeline(for: request).imageTask(with: request)
        imageTasks[imageTask] = key
        defer { imageTasks[imageTask] = nil; cancelledImageTasks.remove(imageTask) }
        var image: UIImage?, failure: ImagePipeline.Error?
        do { image = try await imageTask.image } catch { failure = error }
        guard !Task.isCancelled, !cancelledImageTasks.contains(imageTask),
              generation == sourceGenerations[book.sourceKey, default: 0] else { return nil }
        if let image {
            retainVisibleCover(image, for: book, request: request)
            return LoadedCover(key: key, image: image, generation: generation)
        }
        if isAhead, !Self.isKept(request) {
            missAhead(key, failure)
            return nil
        }
        if coverFailed(for: book, request: request) { return nil }
        return await loadCoverEntry(for: book, source: providedSource, isAhead: isAhead)
    }

    private static let lanes = 2

    var aheadLimit: Int {
        let cover = Int(Self.width) * 960 * 4
        return min(40, max(4, decodedCovers.totalCostLimit / 2 / cover))
    }

    func prefetch(_ books: [HonbakoBook]) {
        let wanted = Self.distinct(books, limit: aheadLimit) { _ in true }
        let near = Set(wanted.map(\.id))
        for (id, task) in ahead where !near.contains(id) {
            task.cancel()
            ahead[id] = nil
        }
        coming = wanted.filter {
            ahead[$0.id] == nil && cachedCover(for: $0) == nil && !usesFailurePlaceholder(for: $0)
                && !missedAhead.contains(key(for: $0))
        }
        fillLanes()
    }

    private func missAhead(_ key: Key, _ failure: ImagePipeline.Error?) {
        switch failure?.dataLoadingError.map({ HonbakoOpenFailure.signal(for: $0) }) {
        case .offline?: coming = []
        case .timedOut?, .unreachable?: coming = []; missedAhead.insert(key)
        default: missedAhead.insert(key)
        }
    }

    private func fillLanes() {
        while ahead.count < Self.lanes, !coming.isEmpty {
            let book = coming.removeFirst()
            guard cachedCover(for: book) == nil else { continue }
            ahead[book.id] = Task { [weak self] in
                await HonbakoSourceUrgency.$current.withValue(.background) { await self?.loadAhead(book) }
                guard !Task.isCancelled else { return }
                self?.ahead[book.id] = nil
                self?.fillLanes()
            }
        }
    }

    private func loadAhead(_ book: HonbakoBook) async {
        if let loader { return await loader(book) }
        if network.currentPath.isConstrained, await onDevice([book]).isEmpty { return }
        guard !Task.isCancelled else { return }
        _ = await loadCoverEntry(for: book, isAhead: true)
    }

    struct Renewal: Sendable {
        let life: TimeInterval
        var delay = Duration.zero
        var rest = Duration.zero

        static let server = Renewal(life: 24 * 60 * 60, delay: .seconds(4))
        static let site = Renewal(life: 7 * 24 * 60 * 60, delay: .seconds(60), rest: .seconds(3))
        static let asked = Renewal(life: 60)
    }

    private enum Look: Hashable { case server, site, asked }

    private func renewal(_ look: Look) -> Renewal {
        switch look {
        case .server: .server
        case .site: siteRenewal
        case .asked: .asked
        }
    }

    private static func isServer(_ sourceKey: String) -> Bool {
        [KomgaSource.sourceKeyPrefix, KavitaSource.sourceKeyPrefix, SuwayomiSource.sourceKeyPrefix]
            .contains { sourceKey.hasPrefix($0 + ".") }
    }

    private func renewLater(_ book: HonbakoBook) {
        let isServer = Self.isServer(book.sourceKey)
        guard isServer || book.isInLibrary, book.coverVolume == nil, !leftInPeace.contains(book.sourceKey),
              agingSeen.insert(book.id).inserted else { return }
        let look: Look = isServer ? .server : .site
        aging[look, default: []].append(book)
        startLooking(look)
    }

    func lookAgain(at books: [HonbakoBook]) {
        let wanted = Self.distinct(books, limit: .max) { $0.coverVolume == nil && $0.coverURL.map(Self.isLocal) == false }
        let ids = Set(wanted.map(\.id))
        aging[.asked] = wanted + (aging[.asked] ?? []).filter { !ids.contains($0.id) }
        startLooking(.asked)
    }

    private func startLooking(_ look: Look) {
        guard looking[look] == nil, aging[look]?.isEmpty == false else { return }
        _ = network
        let renewal = renewal(look)
        looking[look] = Task { [weak self] in
            try? await Task.sleep(for: renewal.delay)
            while let self, aging[look]?.isEmpty == false {
                if look != .asked { await looking[.asked]?.value }
                guard aging[look]?.isEmpty == false, let book = aging[look]?.removeFirst() else { continue }
                let hasAsked = await HonbakoSourceUrgency.$current.withValue(.background) { await renew(book, look) }
                if hasAsked { try? await Task.sleep(for: renewal.rest) }
            }
            self?.looking[look] = nil
        }
    }

    private func renew(_ book: HonbakoBook, _ look: Look) async -> Bool {
        if look != .asked, network.currentPath.isConstrained { return false }
        var source = currentSource(for: book.sourceKey)
        if source == nil { source = await SourceList.shared.source(book.sourceKey) }
        guard let source, let request = await coverRequest(for: book, source: source), request.url != nil else { return false }
        do {
            switch try await Self.look(at: request, olderThan: renewal(look).life, in: pipeline) {
            case .young: return false
            case .same: return true
            case .refused: leaveInPeace(book.sourceKey, look)
            case .changed:
                pipeline.cache.removeCachedImage(for: request, caches: [.memory])
                retainVisibleCover(try await pipeline.image(for: request), for: book, request: request)
                if look == .asked { NotificationCenter.default.post(name: Self.coverReplacedNotification, object: book.id) }
            }
        } catch { leaveInPeace(book.sourceKey, look) }
        return true
    }

    private func leaveInPeace(_ sourceKey: String, _ look: Look) {
        aging[look]?.removeAll { $0.sourceKey == sourceKey }
        if look != .asked { leftInPeace.insert(sourceKey) }
    }

    enum Finding { case young, same, changed, refused }

    nonisolated static func look(at request: ImageRequest, olderThan life: TimeInterval, in pipeline: ImagePipeline) async throws -> Finding {
        var kept = request
        kept.processors = []
        kept.thumbnail = nil
        guard let disk = pipeline.configuration.dataCache as? DataCache,
              let file = disk.url(for: pipeline.cache.makeDataCacheKey(for: kept)),
              let written = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
              Date.now.timeIntervalSince(written) > life,
              let old = try? Data(contentsOf: file) else { return .young }
        func keepOld() { try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path) }
        var fresh = kept
        fresh.priority = .veryLow
        fresh.options = [.disableDiskCacheReads, .disableDiskCacheWrites]
        let data: Data
        do { data = try await pipeline.data(for: fresh).0 } catch {
            guard case .statusCodeUnacceptable(let status)? = error.dataLoadingError as? DataLoader.Error else { throw error }
            keepOld()
            return status == 404 || status == 410 ? .same : .refused
        }
        guard data != old else { keepOld(); return .same }
        guard isCover(data) else { keepOld(); return .refused }
        pipeline.cache.storeCachedData(data, for: kept)
        return .changed
    }

    nonisolated private static func isCover(_ data: Data) -> Bool {
        thumbnail(width: width).makeThumbnail(with: data)?.cgImage.map { min($0.width, $0.height) >= 16 } ?? false
    }

    func requestVisibleCover(for book: HonbakoBook) {
        guard book.coverURL != nil, !usesPreparedPlaceholder(for: book) else { return }
        _ = enqueue([book], lease: nil)
    }

    func preparedCover(for book: HonbakoBook, in batch: PreparedBatch) -> UIImage? {
        guard let entry = batch.entries[book.id], isCurrent(entry, for: book) else { return nil }
        return entry.image
    }

    private func isCurrent(_ entry: LoadedCover, for book: HonbakoBook) -> Bool {
        entry.generation == sourceGenerations[book.sourceKey, default: 0]
            && entry.key == key(for: book)
    }

    private func enqueue(_ books: [HonbakoBook], lease: UUID?) -> Cohort {
        let batch: Cohort
        if let cohort { batch = cohort }
        else { batch = Cohort(); cohort = batch }
        var incoming: [MangaIdentifier] = []
        var seen: Set<MangaIdentifier> = []
        for book in books.prefix(cohortLimit) where seen.insert(book.id).inserted {
            incoming.append(book.id)
            let generation = sourceGenerations[book.sourceKey, default: 0]
            let preferences = preferenceFingerprint(for: book.sourceKey)
            if let old = batch.jobs[book.id], old.book.coverURL == book.coverURL,
               old.book.coverVolume == book.coverVolume,
               old.generation == generation, old.preferences == preferences { continue }
            if batch.jobs[book.id] != nil { cancelImageTasks(for: [book.id]) }
            batch.jobs[book.id] = Job(book: book, generation: generation, preferences: preferences)
            batch.finished.remove(book.id)
            batch.images[book.id] = nil
        }
        seen.removeAll(keepingCapacity: true)
        let priority = (incoming + batch.order).filter { seen.insert($0).inserted }
        let order = Array(priority.prefix(cohortLimit))
        let retained = Set(order)
        let dropped = Set(batch.jobs.keys).subtracting(retained)
        cancelImageTasks(for: dropped)
        batch.jobs = batch.jobs.filter { retained.contains($0.key) }
        batch.images = batch.images.filter { retained.contains($0.key) }
        batch.finished.formIntersection(retained)
        batch.visible.formIntersection(retained)
        batch.order = order
        batch.queue = order.filter { !batch.finished.contains($0) }
        for key in Array(batch.leases.keys) {
            batch.leases[key]?.formIntersection(retained)
            if batch.leases[key]?.isEmpty == true { batch.leases[key] = nil }
        }
        if let lease { batch.leases[lease] = Set(incoming).intersection(retained) }
        else { batch.visible.formUnion(incoming.filter { retained.contains($0) }) }
        releaseWaiters(of: batch)
        if batch.watchdog == nil {
            batch.watchdog = Task { @MainActor [weak self, weak batch] in
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                guard let self, let batch, cohort === batch else { return }
                for (id, ticket) in batch.running {
                    guard let job = batch.jobs[id], job.ticket == ticket,
                          job.generation == sourceGenerations[job.book.sourceKey, default: 0] else { continue }
                    recordVisibleFailure(for: job.book)
                }
                finish(batch)
            }
        }
        advance(batch)
        return batch
    }

    private func advance(_ batch: Cohort) {
        guard cohort === batch else { return }
        while batch.running.count < concurrency, let job = takeJob(from: batch) {
            batch.tasks[job.ticket] = Task { [weak self] in
                guard let self else { return }
                let cover = await warm(job.book)
                let id = job.book.id
                batch.tasks[job.ticket] = nil
                if batch.running[id] == job.ticket { batch.running[id] = nil }
                if batch.jobs[id]?.ticket == job.ticket, job.generation == sourceGenerations[job.book.sourceKey, default: 0] {
                    batch.finished.insert(id)
                    if let cover, isCurrent(cover, for: job.book) { batch.images[id] = cover }
                    releaseWaiters(of: batch)
                }
                advance(batch)
            }
        }
        if batch.running.isEmpty { finish(batch) }
    }

    private func takeJob(from batch: Cohort) -> Job? {
        guard let index = batch.queue.firstIndex(where: { batch.running[$0] == nil }) else { return nil }
        let id = batch.queue.remove(at: index)
        guard let job = batch.jobs[id], !batch.finished.contains(id) else { return takeJob(from: batch) }
        batch.running[id] = job.ticket
        return job
    }

    private func cancel(lease: UUID, in batch: Cohort) {
        guard cohort === batch, let withdrawn = batch.leases.removeValue(forKey: lease) else { return }
        let retained = batch.leases.values.reduce(into: batch.visible) { $0.formUnion($1) }
        let removed = withdrawn.subtracting(retained)
        cancelImageTasks(for: removed)
        for id in removed { batch.jobs[id] = nil; batch.images[id] = nil; batch.finished.remove(id) }
        batch.queue.removeAll { removed.contains($0) }
        batch.order.removeAll { removed.contains($0) }
        if batch.jobs.isEmpty { finish(batch) }
    }

    private func finish(_ batch: Cohort) {
        guard cohort === batch else { return }
        cohort = nil
        batch.watchdog?.cancel()
        cancelImageTasks(for: Set(batch.running.keys))
        batch.tasks.values.forEach { $0.cancel() }
        releaseWaiters(of: batch)
        trim()
        let entries = batch.images.filter { id, cover in
            batch.jobs[id].map { isCurrent(cover, for: $0.book) } ?? false
        }
        NotificationCenter.default.post(name: Self.batchPreparedNotification, object: PreparedBatch(entries: entries))
    }

    private func cancelImageTasks(for ids: Set<MangaIdentifier>) {
        for (task, key) in imageTasks where ids.contains(key.id) {
            cancelledImageTasks.insert(task)
            task.cancel()
        }
    }

    nonisolated static func permitsUnconfiguredSourceCover(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https", components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              let value = components.host?.lowercased() else { return false }
        let credentialFields: Set<String> = ["token", "access_token", "auth_token", "api_key", "apikey", "auth", "authorization", "password", "secret", "session", "sessionid", "jwt"]
        guard !(components.queryItems ?? []).contains(where: {
            credentialFields.contains($0.name.lowercased().replacingOccurrences(of: "-", with: "_"))
        }) else { return false }
        let host = value.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard host.contains("."), !host.contains(":"),
              !host.allSatisfy({ $0.isNumber || $0 == "." }),
              !["localhost", "local", "lan", "internal", "home", "home.arpa"].contains(where: {
                  host == $0 || host.hasSuffix(".\($0)")
              }) else { return false }
        return true
    }

    private func warm(_ book: HonbakoBook) async -> LoadedCover? {
        if let loader {
            await loader(book)
            return rawCachedCover(for: book)
        }
        return await loadCoverEntry(for: book)
    }

    func coverIdentity(for book: HonbakoBook) -> AnyHashable { AnyHashable(key(for: book)) }

    private func key(for book: HonbakoBook, source: HonbakoKit.Source? = nil) -> Key {
        Key(book: book, version: version(of: source ?? currentSource(for: book.sourceKey), for: book.sourceKey),
            preferences: preferenceFingerprint(for: book.sourceKey), generation: sourceGenerations[book.sourceKey, default: 0])
    }

    private func preferenceFingerprint(for sourceKey: String) -> Int {
        if let existing = preferenceFingerprints[sourceKey] { return existing }
        let all = settings ?? UserDefaults.standard.dictionaryRepresentation()
        if settings == nil {
            settings = all
            Task { [weak self] in self?.settings = nil }
        }
        let value = HonbakoSearchSourcePreferences.fingerprint(sourceKey: sourceKey, in: all)
        preferenceFingerprints[sourceKey] = value
        return value
    }

    private func checkPreferencesSoon() {
        guard !checksPreferences, !preferenceFingerprints.isEmpty else { return }
        checksPreferences = true
        Task { [weak self] in
            await Task.yield()
            self?.checksPreferences = false
            self?.invalidateChangedPreferences()
        }
    }

    private func invalidateChangedPreferences() {
        let settings = UserDefaults.standard.dictionaryRepresentation()
        for (sourceKey, previous) in preferenceFingerprints {
            let current = HonbakoSearchSourcePreferences.fingerprint(sourceKey: sourceKey, in: settings)
            guard current != previous else { continue }
            remove(sourceKey: sourceKey)
            preferenceFingerprints[sourceKey] = current
        }
    }

    private func currentSource(for sourceKey: String) -> HonbakoKit.Source? {
        SourceList.opened(sourceKey) ?? resolvedSources[sourceKey]
    }

    private func remove(sourceKey: String) {
        sourceGenerations[sourceKey, default: 0] += 1
        cancelImageTasks(for: Set(imageTasks.values.map(\.id).filter { $0.sourceKey == sourceKey }))
        if let batch = cohort {
            let removed = Set(batch.jobs.keys.filter { $0.sourceKey == sourceKey })
            cancelImageTasks(for: removed)
            for id in removed { batch.jobs[id] = nil; batch.images[id] = nil; batch.finished.remove(id) }
            batch.queue.removeAll { removed.contains($0) }
            batch.order.removeAll { removed.contains($0) }
            batch.visible.subtract(removed)
            releaseWaiters(of: batch)
            if batch.jobs.isEmpty { finish(batch) }
        }
        resolvedSources[sourceKey] = nil
        for key in requests.keys where key.id.sourceKey == sourceKey { decodedCovers.removeObject(forKey: CacheKey(key)) }
        requests = requests.filter { $0.key.id.sourceKey != sourceKey }
        placeholders = placeholders.filter { $0.key.id.sourceKey != sourceKey }
        missedAhead = missedAhead.filter { $0.id.sourceKey != sourceKey }
        leftInPeace.remove(sourceKey)
        NotificationCenter.default.post(name: Self.askAgainNotification, object: sourceKey)
    }

    private func trim() {
        placeholders = placeholders.filter { $0.value.until > .now }
        while requests.count > 256 {
            guard let oldest = requests.min(by: { $0.value.stored < $1.value.stored })?.key else { break }
            requests[oldest] = nil
            decodedCovers.removeObject(forKey: CacheKey(oldest))
        }
        let retainedKeys = Set(requests.keys.map(\.id.sourceKey))
        let activeKeys = Set(imageTasks.values.map(\.id.sourceKey))
        resolvedSources = resolvedSources.filter { retainedKeys.contains($0.key) || activeKeys.contains($0.key) }
    }
}

private extension ImageRequest.UserInfoKey {
    static let waitsForAnother: Self = "com.honbako.waits-for-another"
    static let isKeptCover: Self = "com.honbako.kept-cover"
}
