import CoreGraphics
import Foundation

struct HonbakoPanelCursor: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        case panel(Int)
        case wholePage
        case nextPage
        case previousPage
    }

    let panels: [CGRect]
    private(set) var index: Int?

    init(panels: [CGRect], index: Int? = nil) {
        self.panels = panels
        self.index = index.flatMap { panels.indices.contains($0) ? $0 : nil }
    }

    var currentPanel: CGRect? { index.map { panels[$0] } }

    func stepForward() -> Step {
        guard !panels.isEmpty else { return .nextPage }
        guard let index else { return .panel(0) }
        return index + 1 < panels.count ? .panel(index + 1) : .nextPage
    }

    func stepBack() -> Step {
        guard let index, index > 0 else { return .previousPage }
        return .panel(index - 1)
    }

    mutating func apply(_ step: Step) {
        switch step {
        case .panel(let target) where panels.indices.contains(target): index = target
        case .wholePage: index = nil
        default: break
        }
    }

    static func landing(on panels: [CGRect], forward: Bool) -> HonbakoPanelCursor {
        HonbakoPanelCursor(panels: panels, index: panels.isEmpty ? nil : (forward ? 0 : panels.count - 1))
    }

    static func fit(panel: CGRect, imageFrame: CGRect, viewport: CGSize, margin: CGFloat = 12,
                    minimumScale: CGFloat, maximumScale: CGFloat) -> (rect: CGRect, scale: CGFloat) {
        let rect = CGRect(x: imageFrame.minX + panel.minX * imageFrame.width,
                          y: imageFrame.minY + panel.minY * imageFrame.height,
                          width: panel.width * imageFrame.width, height: panel.height * imageFrame.height)
        guard rect.width > 0, rect.height > 0, viewport.width > 2 * margin, viewport.height > 2 * margin else {
            return (rect, minimumScale)
        }
        let scale = min((viewport.width - 2 * margin) / rect.width, (viewport.height - 2 * margin) / rect.height)
        return (rect, min(max(scale, minimumScale), maximumScale))
    }
}
