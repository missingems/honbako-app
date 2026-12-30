#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import UIKit
import WidgetKit

struct HonbakoSpineShade: View {
    let onRight: Bool
    var isCreased = true
    var scale: CGFloat = 1

    var body: some View {
        if let strip = isCreased ? Self.crease : Self.lap {
            picture(strip)
                .frame(width: (isCreased ? 15 : 7) * scale)
                .scaleEffect(x: onRight ? -1 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onRight ? .trailing : .leading)
                .environment(\.layoutDirection, .leftToRight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    #if HONBAKO_WIDGET_EXTENSION
    private func picture(_ strip: UIImage) -> some View { Image(uiImage: strip).resizable().widgetAccentedRenderingMode(.fullColor) }
    #else
    private func picture(_ strip: UIImage) -> some View { Image(uiImage: strip).resizable() }
    #endif

    private static let crease = strip([(0, 0, 0.30), (0.10, 0, 0.07), (0.42, 1, 0.05), (0.54, 1, 0.20), (0.62, 0, 0.26), (0.74, 0, 0.06), (1, 0, 0)])
    private static let lap = strip([(0, 0, 0.34), (0.35, 0, 0.10), (1, 0, 0)])

    private static func strip(_ stops: [(at: CGFloat, white: CGFloat, alpha: CGFloat)]) -> UIImage? {
        let size = CGSize(width: 60, height: 2), format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = stops.map { UIColor(white: $0.white, alpha: $0.alpha).cgColor } as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: stops.map(\.at)) else { return }
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
        }
    }
}

#endif
