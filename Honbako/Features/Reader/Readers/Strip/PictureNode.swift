import AsyncDisplayKit
import Gifu
import UIKit

final class PictureNode: ASDisplayNode {
    private struct Shown {
        let still: UIImage
        let moving: Data?
    }

    private var shown: Shown?
    var still: UIImage? { shown?.still }

    var surface: GIFImageView? { isNodeLoaded ? view as? GIFImageView : nil }

    override init() {
        super.init()
        setViewBlock { GIFImageView() }
    }

    override func didLoad() {
        super.didLoad()
        put()
    }

    func show(_ still: UIImage, moving: Data? = nil) {
        clear()
        shown = Shown(still: still, moving: moving)
        put()
    }

    func clear() {
        guard shown != nil else { return }
        shown = nil
        surface?.stopAnimatingGIF()
        surface?.prepareForReuse()
        surface?.image = nil
    }

    private func put() {
        guard let shown, let surface else { return }
        surface.image = shown.still
        guard let moving = shown.moving else { return }
        surface.animate(withGIFData: moving)
        if surface.image == nil { surface.image = shown.still }
    }
}
