import UIKit

extension UIViewController {
    func add(child guest: UIViewController, below sibling: UIView? = nil) {
        addChild(guest)
        view.addSubview(guest.view)
        if let sibling { view.insertSubview(guest.view, belowSubview: sibling) }
        guest.didMove(toParent: self)
    }

    func leaveHost() {
        if parent == nil { return }
        willMove(toParent: nil)
        if isViewLoaded { view.removeFromSuperview() }
        removeFromParent()
    }
}
