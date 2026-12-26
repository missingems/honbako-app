import UIKit

@MainActor
final class ReaderLook {
    fileprivate(set) var systemAppearance: (scene: UIWindowScene, registration: any UITraitChangeRegistration)?
    fileprivate(set) var einkEdges: ReaderEInkEdgeView?
    fileprivate(set) var topEdge: HonbakoReaderTopEdgeView?
}

extension ReaderViewController {
    func followSystemAppearance() {
        guard look.systemAppearance == nil, let scene = view.window?.windowScene else { return }
        let registration = scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (scene: UIWindowScene, _: UITraitCollection) in
            self?.systemAppearanceChanged(in: scene)
        }
        look.systemAppearance = (scene, registration)
        systemAppearanceChanged(in: scene)
    }

    func stopFollowingSystemAppearance() {
        if let (scene, registration) = look.systemAppearance { scene.unregisterForTraitChanges(registration) }
        look.systemAppearance = nil
    }

    private func systemAppearanceChanged(in scene: UIWindowScene) {
        let style = scene.traitCollection.userInterfaceStyle
        guard style != ReadingPaper.systemStyle else { return }
        ReadingPaper.systemStyle = style
        guard kind == .text, ReadingPaper.followsSystem else { return }
        NotificationCenter.default.post(name: .init(ReadingPaper.setting), object: nil)
    }

    private func updateEInkEdges() {
        let wanted = kind == .text && ReadingPaper.chosen.shadesEdges
        guard wanted else {
            look.einkEdges?.removeFromSuperview()
            look.einkEdges = nil
            return
        }
        let edges = look.einkEdges ?? ReaderEInkEdgeView(frame: view.bounds)
        edges.frame = view.bounds
        edges.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if let pages = reader?.view, pages.superview == view {
            view.insertSubview(edges, aboveSubview: pages)
        } else {
            view.insertSubview(edges, at: 0)
        }
        look.einkEdges = edges
    }

    private func installTopEdge(color: UIColor) {
        let edge = look.topEdge ?? HonbakoReaderTopEdgeView(frame: .zero)
        edge.color = color
        if let above = look.einkEdges ?? reader?.view, above.superview == view {
            view.insertSubview(edge, aboveSubview: above)
        } else if edge.superview == nil {
            view.insertSubview(edge, at: 0)
        }
        if look.topEdge == nil { edge.setShown(!barsHidden) }
        look.topEdge = edge
        layoutTopEdge()
    }

    func layoutTopEdge() {
        guard let topEdge = look.topEdge, isViewLoaded else { return }
        var covered = view.window?.windowScene?.statusBarManager?.statusBarFrame.height ?? 0
        if let bar = navigationController?.navigationBar, !bar.isHidden, bar.window != nil {
            let frame = bar.convert(bar.bounds, to: view)
            if frame.width > frame.height, frame.minY < view.bounds.height / 4 {
                covered = max(covered, frame.maxY)
            }
        }
        if !barsHidden || topEdge.coveredHeight == 0 {
            topEdge.layout(in: view.bounds, covering: covered)
        }
    }

    func updateTopEdgeVisibility(animated: Bool) {
        guard let topEdge = look.topEdge else { return }
        let shown = !barsHidden
        guard topEdge.isShown != shown else { return }
        layoutTopEdge()
        if animated {
            UIView.animate(withDuration: UINavigationController.hideShowBarDuration, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) { topEdge.setShown(shown) }
        } else {
            topEdge.setShown(shown)
        }
    }

    func updateTextThemeOverride() {
        updateEInkEdges()
        if kind != .text {
            overrideUserInterfaceStyle = .unspecified
            navigationController?.overrideUserInterfaceStyle = .light
            HonbakoReaderNavigationAppearance.apply(to: navigationItem)
            installTopEdge(color: HonbakoReaderNavigationAppearance.surfaceColor)
            return
        }
        let appearance = UINavigationBarAppearance()
        let theme = ReadingPaper.chosen
        appearance.configureWithTransparentBackground()
        installTopEdge(color: ReadingPaper.shownGround)
        if theme != .default {
            appearance.titleTextAttributes = [.foregroundColor: ReadingPaper.shownInk]
            appearance.largeTitleTextAttributes = appearance.titleTextAttributes
            if #available(iOS 26.0, *) {
                appearance.subtitleTextAttributes[.foregroundColor] = ReadingPaper.shownInk.withAlphaComponent(0.7)
            }
        }
        HonbakoReaderNavigationAppearance.clear(from: navigationItem)
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        overrideUserInterfaceStyle = ReadingPaper.shownStyle
        navigationController?.overrideUserInterfaceStyle = overrideUserInterfaceStyle
    }
}
