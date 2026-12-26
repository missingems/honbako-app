import HonbakoKit
import Nuke
import UIKit

private struct HonbakoPagePreviewProcessor: ImageProcessing, Hashable {
    let resize: ImageProcessors.Resize
    let page: String

    var identifier: String { resize.identifier }

    func process(_ image: UIImage) -> UIImage? { resize.process(image) }
}

@MainActor
final class HonbakoPageThumbnailLoader {
    private let strips = NSCache<NSString, UIImage>()
    private let hovers = NSCache<NSString, UIImage>()
    private let temporaryStore = ReaderTemporaryPageStore()
    private let mangaKey: String
    private let pipeline: ImagePipeline

    init(mangaKey: String = "", pipeline: ImagePipeline = .shared) {
        self.mangaKey = mangaKey
        self.pipeline = pipeline
        strips.totalCostLimit = 16 * 1024 * 1024
        hovers.totalCostLimit = 32 * 1024 * 1024
    }

    private func identity(for page: ChapterPage, position: Int) -> String {
        let artwork = page.picture.map { String(ObjectIdentifier($0).hashValue) } ?? page.fileName ?? ""
        return "sumi-preview-v5-leaf|\(page.sourceKey)|\(mangaKey)|\(page.chapterKey)|\(page.index)|\(position)|\(artwork)"
    }

    private func cache(forHover: Bool) -> NSCache<NSString, UIImage> { forHover ? hovers : strips }

    func cachedImage(for page: ChapterPage, position: Int, forHover: Bool = false) -> UIImage? {
        cache(forHover: forHover).object(forKey: identity(for: page, position: position) as NSString)
    }

    func image(for page: ChapterPage, position: Int, source: HonbakoKit.Source?, forHover: Bool = false) async -> UIImage? {
        let identity = identity(for: page, position: position)
        if let cached = cache(forHover: forHover).object(forKey: identity as NSString) { return cached }
        let image: UIImage?
        if let picture = page.picture {
            image = await HonbakoPreviewCropper.shared.prepare(picture, forHover: forHover)
        } else {
            guard let place = await temporaryStore.whereabouts(of: page), !Task.isCancelled else { return nil }
            var request = await PageContentLoader.plainRequest(for: place.url.documentsFile() ?? place.url,
                                                               context: place.context, source: source)
            request.processors.append(HonbakoPagePreviewProcessor(
                resize: HonbakoPreviewCropper.thumbnailProcessor(forHover: forHover), page: identity))
            request.priority = forHover ? .normal : .low
            let fetch = HonbakoPageImageFetch(pipeline: pipeline)
            image = try? await fetch.response(for: request).image
        }
        guard !Task.isCancelled else { return nil }
        guard let image else { return nil }
        let cropped = await HonbakoPreviewCropper.shared.crop(image)
        guard !Task.isCancelled else { return nil }
        cache(forHover: forHover).setObject(cropped, forKey: identity as NSString,
                                            cost: (cropped.cgImage?.bytesPerRow ?? 0) * (cropped.cgImage?.height ?? 0))
        return cropped
    }

    deinit {
        let store = temporaryStore
        Task { await store.removeAll() }
    }
}
