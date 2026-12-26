import UIKit

final class ReaderBookSpreadViewController: BaseViewController {
    let leaves: [UIViewController]
    private let readsRightToLeft: Bool
    private let spine = ReaderBookSpineView()
    private var bindingLighting: [ObjectIdentifier: CALayer] = [:]

    init(leaves: [UIViewController], readsRightToLeft: Bool = false) {
        self.leaves = leaves
        self.readsRightToLeft = readsRightToLeft
        super.init()
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func buildScreen() { attachLeaves() }

    func attachLeaves() {
        loadViewIfNeeded()
        view.backgroundColor = HonbakoPaperSurface.backgroundColor
        if spine.superview !== view { view.insertSubview(spine, at: 0) }
        for leaf in leaves where leaf.parent !== self {
            leaf.leaveHost()
            addChild(leaf)
            leaf.view.translatesAutoresizingMaskIntoConstraints = true
            leaf.view.autoresizingMask = []
            view.addSubview(leaf.view)
            leaf.didMove(toParent: self)
        }
        for leaf in leaves { leaf.view.isHidden = false }
        updateAccessibilityLeaves()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard leaves.count == 2 else { return }
        let half = view.bounds.width / 2
        for (index, leaf) in leaves.enumerated() where leaf.parent === self {
            let frame = CGRect(x: view.bounds.minX + CGFloat(index) * half, y: view.bounds.minY,
                               width: half, height: view.bounds.height)
            if leaf.view.frame != frame { leaf.view.frame = frame }
            let edge: ReaderBookSpineView.BindingEdge = index == 0 ? .right : .left
            if let page = leaf as? ReaderPageViewController {
                page.bookBindingEdge = edge
                page.updatePaperShape()
            } else if let wide = leaf as? ReaderBookWideLeafViewController {
                wide.bookBindingEdge = edge
                wide.updatePaperShape()
            } else if let index = leaf as? HonbakoIndexLeafViewController {
                index.bookBindingEdge = edge
                index.updatePaperShape()
            }
            updateBindingLighting(for: leaf, edge: edge)
            leaf.view.layoutIfNeeded()
        }
        spine.update(pageFrames: leaves.filter { $0.parent === self }.map { $0.view.frame }, enabled: true)
    }

    func releaseLeaves() {
        bindingLighting.values.forEach { $0.removeFromSuperlayer() }
        bindingLighting.removeAll()
        for leaf in leaves where leaf.parent === self { leaf.leaveHost() }
        updateAccessibilityLeaves()
    }

    private func updateBindingLighting(for leaf: UIViewController, edge: ReaderBookSpineView.BindingEdge) {
        let identity = ObjectIdentifier(leaf)
        let lighting: CALayer
        if let existing = bindingLighting[identity] { lighting = existing }
        else {
            lighting = CALayer()
            lighting.name = ReaderBookSpineView.bindingLightingName
            lighting.zPosition = 32
            bindingLighting[identity] = lighting
        }
        if lighting.superlayer !== leaf.view.layer { leaf.view.layer.addSublayer(lighting) }
        for other in leaf.view.layer.sublayers ?? []
        where other !== lighting && other.name == ReaderBookSpineView.bindingLightingName {
            other.removeFromSuperlayer()
        }
        ReaderBookSpineView.updateBindingLighting(lighting, in: leaf.view.bounds, edge: edge)
    }

    private func updateAccessibilityLeaves() {
        node.isAccessibilityElement = false
        let visible = leaves.filter { $0.parent === self && !$0.view.isHidden }.map { $0.view! }
        node.accessibilityElements = readsRightToLeft ? Array(visible.reversed()) : visible
    }
}
