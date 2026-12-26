import CoreGraphics
import Foundation

enum HonbakoPanelFraming {
    struct Frame: Equatable, Sendable {
        var scale: CGFloat
        var center: CGPoint

        func shown(in viewport: CGSize) -> CGRect {
            CGRect(x: center.x - viewport.width / scale / 2, y: center.y - viewport.height / scale / 2,
                   width: viewport.width / scale, height: viewport.height / scale)
        }
    }

    static let margin: CGFloat = 12
    static let sharedScale: CGFloat = 0.7
    static let mostMagnified: CGFloat = 4
    static let ease: CGFloat = 0.6

    static func frames(for panels: [CGRect], imageFrame: CGRect, viewport: CGSize, baseline: CGFloat) -> [Frame] {
        guard viewport.width > 2 * margin, viewport.height > 2 * margin, imageFrame.width > 0, imageFrame.height > 0 else {
            return panels.map { _ in Frame(scale: baseline, center: CGPoint(x: imageFrame.midX, y: imageFrame.midY)) }
        }
        let fits = panels.map {
            HonbakoPanelCursor.fit(panel: $0, imageFrame: imageFrame, viewport: viewport, margin: margin,
                                   minimumScale: baseline, maximumScale: baseline * mostMagnified)
        }
        var scales = fits.map(\.scale)
        var start = 0
        while start < fits.count {
            var end = start, least = fits[start].scale, most = least
            while end + 1 < fits.count {
                let next = fits[end + 1].scale
                guard min(least, next) >= sharedScale * max(most, next) else { break }
                (least, most) = (min(least, next), max(most, next))
                end += 1
            }
            for index in start...end { scales[index] = least }
            start = end + 1
        }
        var frames: [Frame] = []
        for (index, fit) in fits.enumerated() {
            let scale = scales[index], before = frames.last?.center
            frames.append(Frame(scale: scale, center: CGPoint(
                x: place(fit.rect.minX, fit.rect.maxX, before: before?.x, page: (imageFrame.minX, imageFrame.maxX),
                         view: viewport.width / scale, margin: margin / scale),
                y: place(fit.rect.minY, fit.rect.maxY, before: before?.y, page: (imageFrame.minY, imageFrame.maxY),
                         view: viewport.height / scale, margin: margin / scale))))
        }
        return frames
    }

    private static func place(_ low: CGFloat, _ high: CGFloat, before: CGFloat?, page: (CGFloat, CGFloat),
                              view: CGFloat, margin: CGFloat) -> CGFloat {
        let middle = (low + high) / 2
        guard page.1 - page.0 + 2 * margin > view else { return (page.0 + page.1) / 2 }
        let room = max(0, (view - (high - low)) / 2 - margin) * ease
        let wanted = min(max(before ?? middle, middle - room), middle + room)
        return min(max(wanted, page.0 - margin + view / 2), page.1 + margin - view / 2)
    }

    static func duration(from old: CGRect, to new: CGRect) -> TimeInterval {
        guard old.width > 0, old.height > 0, new.width > 0, new.height > 0 else { return 0.45 }
        let view = max(min(old.width, new.width), 1), tall = max(min(old.height, new.height), 1)
        let travel = hypot((new.midX - old.midX) / view, (new.midY - old.midY) / tall)
        let zoom = abs(log2(old.width / new.width))
        return min(0.75, 0.36 + 0.2 * Double(min(travel, 1.5)) + 0.14 * Double(zoom))
    }
}
