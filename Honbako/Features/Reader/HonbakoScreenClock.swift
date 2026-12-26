import UIKit

extension CADisplayLink {
    @MainActor
    static func following(_ view: UIView?, target: Any, selector: Selector) -> CADisplayLink {
        if let scene = view?.window?.windowScene {
            if #available(iOS 27.0, *) {
                if let link = scene.displayLink(target: target, selector: selector) { return link }
            } else if let link = scene.screen.displayLink(withTarget: target, selector: selector) {
                return link
            }
        }
        return CADisplayLink(target: target, selector: selector)
    }
}
