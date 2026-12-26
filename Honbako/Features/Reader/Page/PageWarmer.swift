import HonbakoKit
import Nuke

@MainActor
final class PageWarmer {
    private let nuke: ImagePrefetcher
    private let decodes: Bool
    private var reached: [String: Int] = [:]
    private var round = 0

    init(decodes: Bool = false, pipeline: ImagePipeline = .shared) {
        self.decodes = decodes
        nuke = ImagePrefetcher(pipeline: pipeline, destination: decodes ? .memoryCache : .diskCache, maxConcurrentRequestCount: 2)
    }

    func warm(_ pages: [ChapterPage], first count: Int, of chapter: String, from sourceKey: String,
              room: PageContentLoader.Room = .init()) async {
        let ahead = pages.prefix(count).dropFirst(reached[chapter] ?? 0)
        guard !ahead.isEmpty else { return }
        reached[chapter] = ahead.endIndex

        let wanted = ahead.compactMap { page -> (URL, PageContext?)? in
            guard case .at(let url, let context) = page.content, decodes || !url.isFileURL else { return nil }
            return (url, context)
        }
        guard !wanted.isEmpty else { return }
        let round = round, source = await SourceList.shared.source(sourceKey)
        var requests: [ImageRequest] = []
        for (url, context) in wanted {
            requests.append(await PageContentLoader.request(for: url, context: context, source: source, width: room.width,
                                                            scale: room.scale, urgency: .foreground))
        }
        if round == self.round { nuke.startPrefetching(with: requests) }
    }

    func cool() {
        round += 1
        reached = [:]
        nuke.stopPrefetching()
    }
}
