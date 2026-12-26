import SwiftUI
import UIKit

@MainActor
final class HonbakoPlaceholderPress: NSObject {
    static let shared = HonbakoPlaceholderPress()
    static let patience: CFTimeInterval = 0.12

    struct Page: Hashable {
        let title: String
        let author: String
        let size: CGSize
        let scale: CGFloat
        let dynamicType: DynamicTypeSize
        let colorScheme: ColorScheme
    }

    private final class PageKey: NSObject {
        let page: Page
        init(_ page: Page) { self.page = page }
        override var hash: Int { page.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? PageKey)?.page == page }
    }

    private struct Order {
        weak var tile: HonbakoGridBookView?
        let due: CFTimeInterval
    }

    private let prints: NSCache<PageKey, UIImage> = {
        let cache = NSCache<PageKey, UIImage>()
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()
    private var orders: [Order] = []
    private var frames: CADisplayLink?

    func known(_ page: Page) -> UIImage? { prints.object(forKey: PageKey(page)) }

    func print(_ page: Page) -> UIImage? {
        if let known = known(page) { return known }
        let renderer = ImageRenderer(content: BookPrintedFrontCover(book: .init(id: "", title: page.title, author: page.author))
            .frame(width: page.size.width, height: page.size.height)
            .environment(\.dynamicTypeSize, page.dynamicType)
            .environment(\.colorScheme, page.colorScheme))
        renderer.scale = page.scale
        guard let print = renderer.uiImage else { return nil }
        prints.setObject(print, forKey: PageKey(page), cost: print.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        return print
    }

    func order(for tile: HonbakoGridBookView, after delay: CFTimeInterval) {
        guard !orders.contains(where: { $0.tile === tile }) else { return }
        orders.append(Order(tile: tile, due: CACurrentMediaTime() + delay))
        guard frames == nil else { return }
        let frames = CADisplayLink.following(tile, target: self, selector: #selector(nextFrame))
        frames.add(to: .main, forMode: .common)
        self.frames = frames
    }

    @objc private func nextFrame() {
        orders.removeAll { $0.tile?.wantsPrint != true }
        guard !orders.isEmpty else {
            frames?.invalidate()
            frames = nil
            return
        }
        let now = CACurrentMediaTime()
        let due = orders.indices.filter { orders[$0].due <= now }
        guard let next = due.first(where: { orders[$0].tile?.isOnScreen == true }) ?? due.first else { return }
        orders.remove(at: next).tile?.takePrint()
    }
}
