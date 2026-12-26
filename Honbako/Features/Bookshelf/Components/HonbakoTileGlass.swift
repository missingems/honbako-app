import SwiftUI
import UIKit

struct HonbakoTileGlass: UIViewRepresentable {
    var tint: UIColor?
    private static let idle = HonbakoIdleViews<Pane>()

    func makeUIView(context: Context) -> Pane {
        let pane = Self.idle.take() ?? Pane()
        pane.show(tint)
        return pane
    }

    func updateUIView(_ pane: Pane, context: Context) { pane.show(tint) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Pane, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleUIView(_ pane: Pane, coordinator: ()) { idle.put(pane) }

    final class Pane: UIVisualEffectView {
        private var tint: UIColor?

        init() {
            super.init(effect: HonbakoSystemLooks.glass())
            if HonbakoSystemLooks.hasGlass { honbakoRoundIntoCapsule() }
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { nil }

        func show(_ tint: UIColor?) {
            guard tint != self.tint else { return }
            self.tint = tint
            honbakoShowGlass(tint: tint)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if !HonbakoSystemLooks.hasGlass { honbakoRoundIntoCapsule() }
        }
    }
}

@MainActor
final class HonbakoIdleViews<Content: UIView> {
    private var views: [Content] = []
    private let limit = 48

    func put(_ view: Content) {
        guard views.count < limit else { return }
        views.append(view)
    }

    func take() -> Content? {
        views.lastIndex { $0.superview == nil }.map { views.remove(at: $0) }
    }
}
