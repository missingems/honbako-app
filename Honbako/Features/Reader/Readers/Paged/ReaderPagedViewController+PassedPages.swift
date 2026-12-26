import HonbakoKit
import Nuke
import UIKit

@MainActor
final class HonbakoPassedPages {
    static let pixelSize: CGFloat = 640
    private(set) var prints: [Int: UIImage] = [:]
    private var chapter: String?
    private var unavailable: Set<Int> = []
    fileprivate var task: Task<Void, Never>?

    func follow(chapter key: String?) {
        guard chapter != key else { return }
        chapter = key
        task?.cancel()
        task = nil
        prints = [:]
        unavailable = []
    }

    func forget(after page: Int) {
        prints = prints.filter { $0.key <= page }
        unavailable = unavailable.filter { $0 <= page }
    }

    subscript(page: Int) -> UIImage? { prints[page] }

    func keep(_ image: UIImage, for page: Int, of key: String?) {
        guard key == chapter else { return }
        prints[page] = image
    }

    fileprivate func fail(_ page: Int, of key: String?) { if key == chapter { unavailable.insert(page) } }
    fileprivate func wants(_ page: Int) -> Bool { prints[page] == nil && !unavailable.contains(page) }

    fileprivate func trim(to pages: ClosedRange<Int>) {
        prints = prints.filter { pages.contains($0.key) }
    }

    deinit { task?.cancel() }

    nonisolated static func small(_ image: UIImage) -> UIImage? {
        ImageProcessors.Resize(size: CGSize(width: pixelSize, height: pixelSize), unit: .pixels, contentMode: .aspectFit)
            .process(image)
    }
}

extension ReaderPagedViewController {
    func honbakoPreparePassedPages() {
        guard let chapter, pageList.chapter?.id == chapter.id, !pageList.pages.isEmpty else { return }
        let key = chapter.key
        passedPages.follow(chapter: key)
        let shown = (pager?.viewControllers ?? []).flatMap(displayPages(in:)).filter { $0 > 0 && $0 <= displayPageCount }
        guard let first = shown.min().map(actualPageIndex(from:)), first >= 1 else { return }
        let last = max(first, shown.max().map(actualPageIndex(from:)) ?? first)
        let limit = HonbakoLastSpreadStore.earlierPageLimit
        passedPages.trim(to: max(1, first - limit - 4)...(last + limit))
        let wanted = stride(from: last, through: max(1, first - limit), by: -1).filter(passedPages.wants)
        passedPages.task?.cancel()
        guard !wanted.isEmpty else { return }
        passedPages.task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            for page in wanted {
                guard !Task.isCancelled else { return }
                while let self, !isStill {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled else { return }
                }
                guard let self, pageList.pages.indices.contains(page - 1) else { return }
                guard passedPages.wants(page) else { continue }
                let held = showPageNumber(forCanonicalPage: page)
                let print: UIImage?
                if let image = entry(atDisplayPage: held)?.leaf.pageView?.imageView.image {
                    print = await Task.detached(priority: .utility) { HonbakoPassedPages.small(image) }.value
                } else {
                    print = await passedPrint(of: pageList.pages[page - 1])
                }
                guard !Task.isCancelled else { return }
                if let print { passedPages.keep(print, for: page, of: key) } else { passedPages.fail(page, of: key) }
            }
        }
    }

    private func passedPrint(of page: ChapterPage) async -> UIImage? {
        if let image = page.picture {
            return await Task.detached(priority: .utility) { HonbakoPassedPages.small(image) }.value
        }
        guard let address = await imageAddress(of: page), !Task.isCancelled else { return nil }
        let remote = !address.url.isFileURL
        var request = await PageContentLoader.plainRequest(for: address.url, context: address.context, source: address.source,
                                                           urgency: .foreground)
        request.processors.append(ImageProcessors.Resize(size: CGSize(width: HonbakoPassedPages.pixelSize,
                                                                      height: HonbakoPassedPages.pixelSize),
                                                         unit: .pixels, contentMode: .aspectFit))
        request.priority = .veryLow
        request.options.insert(.disableMemoryCacheWrites)
        if remote { request.options.insert(.returnCacheDataDontLoad) }
        return try? await ImagePipeline.shared.image(for: request)
    }

    func imageAddress(of page: ChapterPage) async -> (url: URL, context: PageContext?, source: HonbakoKit.Source?)? {
        guard let place = await temporaryPageStore.whereabouts(of: page) else { return nil }
        guard case .at = page.content, let sourceId else { return (place.url, place.context, nil) }
        return (place.url, place.context, await SourceList.shared.source(sourceId))
    }

    func honbakoAdoptPassedPages(_ kept: [UIImage]) {
        guard let chapter, !kept.isEmpty else { return }
        passedPages.follow(chapter: chapter.key)
        for (slot, image) in zip(slotsBeforeSpread(limit: kept.count), kept) {
            guard case .page(let page) = slot else { continue }
            let canonical = actualPageIndex(from: page)
            if graph.plan == nil, let entry = entry(atDisplayPage: page), isWidePage(entry) { break }
            if passedPages[canonical] == nil { passedPages.keep(image, for: canonical, of: chapter.key) }
        }
    }
}
