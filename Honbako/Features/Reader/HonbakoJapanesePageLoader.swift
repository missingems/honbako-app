import HonbakoKit
import Nuke
import UIKit

@MainActor
final class HonbakoJapanesePageLoader {
    private let temporaryStore = ReaderTemporaryPageStore()

    func image(for page: ChapterPage, source: HonbakoKit.Source?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let picture = page.picture { return picture }
        guard let place = await temporaryStore.whereabouts(of: page), !Task.isCancelled else { return nil }
        var request = await PageContentLoader.plainRequest(for: place.url.documentsFile() ?? place.url,
                                                           context: place.context, source: source)
        request.priority = .normal
        let image = try? await ImagePipeline.shared.image(for: request)
        return Task.isCancelled ? nil : image
    }

    deinit {
        let store = temporaryStore
        Task { await store.removeAll() }
    }
}
