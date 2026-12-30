#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import ImageIO
import SwiftUI
import UIKit
import WidgetKit

struct HonbakoWidgetCover: View {
    private typealias Binding = HonbakoWidgetSnapshot.Binding

    let book: HonbakoWidgetSnapshot.Book?
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let binding = book?.binding ?? Binding()
        GeometryReader { geometry in
            let scale = geometry.size.width / Binding.tile.width
            let print = binding.print.applying(.init(scaleX: scale, y: scale))
            ZStack(alignment: .topLeading) {
                bound(binding, scale: scale)
                cover(size: print.size)
                    .frame(width: print.width, height: print.height)
                    .overlay { HonbakoSpineShade(onRight: binding.spineOnRight, isCreased: !binding.isHardback, scale: scale) }
                    .clipShape(Self.shape(binding, scale: scale))
                    .offset(x: print.minX, y: print.minY)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func bound(_ binding: Binding, scale: CGFloat) -> some View {
        let print = binding.print, margin = Binding.margin(print.height)
        let size = CGSize(width: (print.width + margin.left + margin.right) * scale, height: (print.height + margin.top + margin.bottom) * scale)
        if let picture = Self.body(binding.body, dark: colorScheme == .dark, height: size.height * min(displayScale, 2)) {
            Image(decorative: picture, scale: displayScale)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .frame(width: size.width, height: size.height)
                .offset(x: (print.minX - margin.left) * scale, y: (print.minY - margin.top) * scale)
        } else {
            Color(white: 0.28)
                .frame(width: Binding.tile.width * scale, height: print.height * scale)
                .clipShape(.rect(cornerRadius: 3 * scale))
                .shadow(color: .black.opacity(renderingMode == .fullColor ? 0.22 : 0), radius: 2, x: 1, y: 1)
                .offset(y: print.minY * scale)
        }
    }

    private static func shape(_ binding: Binding, scale: CGFloat) -> UnevenRoundedRectangle {
        let radius = (binding.isHardback ? 3.5 : 2) * scale
        return binding.spineOnRight ? .init(topLeadingRadius: radius, bottomLeadingRadius: radius) : .init(bottomTrailingRadius: radius, topTrailingRadius: radius)
    }

    @ViewBuilder
    private func cover(size: CGSize) -> some View {
        if let url = HonbakoWidgetSnapshot.coverURL(file: book?.coverFile),
           let image = Self.image(at: url, height: size.height * displayScale) {
            Image(decorative: image, scale: displayScale)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .scaledToFill()
        } else {
            titlePage(width: size.width)
        }
    }

    static func image(at url: URL, height: CGFloat) -> CGImage? {
        guard height > 0, let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(height.rounded(.up))
        ] as CFDictionary)
    }

    private static let bodies: NSCache<NSString, CGImage> = { let cache = NSCache<NSString, CGImage>(); cache.countLimit = 3; return cache }()

    private static func body(_ name: String?, dark: Bool, height: CGFloat) -> CGImage? {
        guard let name, let url = HonbakoWidgetSnapshot.bodyURL(file: Binding.file(name, dark: dark)) else { return nil }
        let key = "\(url.path)|\(Int(height))" as NSString
        if let known = bodies.object(forKey: key) { return known }
        guard let image = image(at: url, height: height) else { return nil }
        bodies.setObject(image, forKey: key)
        return image
    }

    private func titlePage(width: CGFloat) -> some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground).opacity(renderingMode == .fullColor ? 1 : 0.2)
            Text(width < 40 ? "" : book?.title ?? "")
                .font(.system(size: width * 0.13, weight: .semibold))
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.center)
                .lineLimit(4).minimumScaleFactor(0.6)
                .padding(.horizontal, width * 0.15)
        }
    }
}

#endif
