import HonbakoKit
import Nuke
import UIKit

@MainActor
final class PageContentLoader {
    enum Found {
        case picture(UIImage, gif: Data? = nil, file: URL? = nil)
        case writing(String)
        case nothing
        case letGo
    }

    struct Room {
        var width: CGFloat?
        var scale: CGFloat?
        var takesAsIs = false
    }

    private struct Errand {
        let id: Int
        let address: URL
        var waiting: [CheckedContinuation<Found, Never>] = []
    }

    @TaskLocal nonisolated static var pauses: [Duration] = [.milliseconds(700), .milliseconds(2500)]

    private let store: ReaderTemporaryPageStore
    private let pipeline: ImagePipeline
    private let fetch: HonbakoPageImageFetch
    private var wanted: HonbakoKit.Page.Leaf?
    private var errand: Errand?
    private var lastRequest: ImageRequest?
    private var turn = 0

    var isFetching: Bool { errand != nil }

    init(store: ReaderTemporaryPageStore, pipeline: ImagePipeline = .shared) {
        (self.store, self.pipeline) = (store, pipeline)
        fetch = HonbakoPageImageFetch(pipeline: pipeline)
    }

    func content(of page: ChapterPage, in room: Room, fresh: Bool = false,
                 from source: () async -> HonbakoKit.Source?) async -> Found {
        if wanted != page.shown {
            letGo()
            (wanted, lastRequest) = (page.shown, nil)
        }
        let turn = turn
        #if DEBUG
        if let delay = HonbakoBookOpeningDebug.pageImageDelay {
            try? await Task.sleep(for: .seconds(delay))
            guard turn == self.turn, !Task.isCancelled else { return .letGo }
        }
        #endif
        switch page.shown {
        case .drawn(let picture): return .picture(room.takesAsIs ? picture : Self.prepared(picture, for: room))
        case .written(let writing): return .writing(writing)
        case .at(let url, let context): return await picture(at: url, context: context, in: room, fresh: fresh, from: source)
        case .packed(let path, let archive):
            let file = await store.storeArchiveEntry(from: archive, path: path)
            guard turn == self.turn, !Task.isCancelled else { return .letGo }
            guard let file else { return .nothing }
            guard page.isWriting else { return await picture(at: file, context: nil, in: room, fresh: fresh) { nil } }
            return (try? String(contentsOf: file, encoding: .utf8)).map(Found.writing) ?? .nothing
        }
    }

    func letGo() {
        turn += 1
        fetch.cancel()
        settle(.letGo)
    }

    func forget() {
        if let lastRequest { pipeline.cache.removeCachedImage(for: lastRequest) }
        if case .at(let url, _) = wanted { pipeline.cache.removeCachedImage(for: ImageRequest(url: url)) }
    }

    private func picture(at address: URL, context: PageContext?, in room: Room, fresh: Bool,
                         from source: () async -> HonbakoKit.Source?) async -> Found {
        if errand?.address == address { return await withCheckedContinuation { errand?.waiting.append($0) } }
        letGo()
        let id = turn
        errand = Errand(id: id, address: address)

        var found = Found.nothing
        for attempt in 0... {
            var request = await Self.request(for: address, context: context, source: await source(),
                                             width: room.width, scale: room.scale)
            guard errand?.id == id else { return .letGo }
            if fresh || attempt > 0 { request = HonbakoPageImageRetryRequest.make(from: request) }
            lastRequest = request
            do {
                let picture = try await fetch.response(for: request).container
                let isWhole = address.isFileURL && !request.processors.contains { $0 is MarginTrimmer }
                found = .picture(picture.image, gif: picture.type == .gif ? picture.data : nil, file: isWhole ? address : nil)
            } catch {
                guard errand?.id == id else { return .letGo }
                if HonbakoPageImageLoadCancellation.contains(error) {
                    found = .letGo
                } else if !address.isFileURL, attempt < Self.pauses.count, HonbakoPassingFailure.isLikely(error) {
                    try? await Task.sleep(for: Self.pauses[attempt])
                    guard errand?.id == id else { return .letGo }
                    if !Task.isCancelled { continue }
                }
            }
            break
        }
        guard errand?.id == id else { return .letGo }
        let answer = Task.isCancelled ? .letGo : found
        settle(answer)
        return answer
    }

    private func settle(_ found: Found) {
        let waiting = errand?.waiting ?? []
        errand = nil
        waiting.forEach { $0.resume(returning: found) }
    }

    private static func prepared(_ picture: UIImage, for room: Room) -> UIImage {
        steps(for: room).reduce(picture) { $1.process($0) ?? $0 }
    }

    private static func steps(for room: Room) -> [any ImageProcessing] {
        let settings = UserDefaults.standard
        var steps: [any ImageProcessing] = settings.bool(forKey: "Reader.cropBorders") ? [MarginTrimmer()] : []
        if settings.bool(forKey: "Reader.downsampleImages"), let width = room.width, width > 0 {
            steps.append(DownsampleProcessor(width: width, scaleFactor: room.scale))
        }
        return steps
    }

    static func request(for url: URL, context: PageContext? = nil, source: HonbakoKit.Source?, width: CGFloat? = nil,
                        scale: CGFloat? = nil, urgency: HonbakoSourceUrgency = .reading) async -> ImageRequest {
        var (address, notes) = (url, context)
        if !url.isFileURL {
            (address, notes) = await HonbakoChapterPageListCache.shared.address(of: url, context: context)
        }
        let steps = steps(for: Room(width: width, scale: scale))
        var transport = URLRequest(url: address)
        if !url.isFileURL, let source {
            do {
                transport = try await HonbakoSourceUrgency.$current.withValue(urgency) { [address, notes] in
                    try await source.preparedImageRequest(for: address, context: notes)
                }
            } catch {
                let trouble = HonbakoPassingFailure.Unprepared(cause: error)
                return ImageRequest(id: address.absoluteString, data: { throw trouble }, processors: steps)
            }
        }
        let edges = HonbakoPageEdgePreparationProcessor(request: transport, sourceKey: source?.key, sourceVersion: source?.version,
                                                        pageContext: notes, processors: steps)
        return ImageRequest(urlRequest: transport, processors: steps + [edges])
    }

    static func plainRequest(for url: URL, context: PageContext?, source: HonbakoKit.Source?,
                             urgency: HonbakoSourceUrgency = .reading) async -> ImageRequest {
        var request = await request(for: url, context: context, source: source, urgency: urgency)
        request.processors.removeAll { $0 is DownsampleProcessor || $0 is HonbakoPageEdgePreparationProcessor }
        return request
    }
}
