import HonbakoKit
import SwiftUI

struct HonbakoPrintedBook: ViewModifier {
    static let pageDepth: CGFloat = 3
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage(ReadingMode.preferenceKey) private var defaultReadingMode = "auto"
    @AppStorage private var seriesReadingMode: String?
    private let viewer: Viewer

    init(manga: HonbakoKit.Manga) {
        viewer = manga.viewer
        _seriesReadingMode = AppStorage(ReadingMode.preferenceKey(for: manga.identifier))
    }

    private var rightToLeft: Bool {
        ReadingMode.resolve(series: seriesReadingMode, default: defaultReadingMode,
                            source: ReadingMode.sourceMode(viewer: viewer),
                            sourceDecidesReader: viewer != .unknown) == .rtl
    }

    fileprivate static func cover(openOnLeft: Bool) -> UnevenRoundedRectangle {
        openOnLeft
            ? UnevenRoundedRectangle(topLeadingRadius: 2.5, bottomLeadingRadius: 2.5)
            : UnevenRoundedRectangle(bottomTrailingRadius: 2.5, topTrailingRadius: 2.5)
    }

    func body(content: Content) -> some View {
        let openOnLeft = rightToLeft
        let openOnLeading = openOnLeft == (layoutDirection == .leftToRight)
        let cover = Self.cover(openOnLeft: openOnLeading)
        let outward: CGFloat = openOnLeft ? -1 : 1
        content
            .overlay { HonbakoSpineShade(onRight: openOnLeft) }
            .clipShape(cover)
            .overlay { HonbakoBookEdgeArt(part: .rim, openOnLeft: openOnLeft) }
            .background(alignment: openOnLeading ? .leading : .trailing) {
                HonbakoBookEdgeArt(part: .pages, openOnLeft: openOnLeft)
                    .frame(width: Self.pageDepth + 2)
                    .padding(.vertical, 2)
                    .offset(x: outward * Self.pageDepth)
                    .accessibilityHidden(true)
            }
            .background {
                HonbakoBookSilhouette(pageDepth: Self.pageDepth, openOnLeft: openOnLeft)
                    .fill(.black)
                    .shadow(color: .black.opacity(0.55), radius: 3, x: outward * 1.5, y: 2.5)
                    .accessibilityHidden(true)
            }
    }
}

private struct HonbakoBookSilhouette: Shape {
    let pageDepth: CGFloat
    let openOnLeft: Bool
    var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addPath(HonbakoPrintedBook.cover(openOnLeft: openOnLeft).path(in: rect))
        path.addRoundedRect(in: CGRect(x: openOnLeft ? rect.minX - pageDepth : rect.maxX - 2,
                                      y: rect.minY + 2, width: pageDepth + 2, height: max(0, rect.height - 4)),
                            cornerSize: CGSize(width: 1, height: 1))
        return path
    }
}

private struct HonbakoBookEdgeArt: View {
    enum Part: String { case rim, pages }
    let part: Part
    let openOnLeft: Bool
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { geometry in
            if let image = Self.image(part, size: geometry.size, openOnLeft: openOnLeft, scale: scale) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        return cache
    }()

    static func image(_ part: Part, size: CGSize, openOnLeft: Bool, scale: CGFloat) -> UIImage? {
        let size = CGSize(width: (size.width * 2).rounded() / 2, height: (size.height * 2).rounded() / 2)
        guard size.width >= 1, size.height >= 1, size.width < 4000, size.height < 4000 else { return nil }
        let key = "\(part.rawValue)|\(size.width)x\(size.height)|\(openOnLeft)|\(scale)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: size)
            switch part {
            case .rim: drawRim(in: rect, openOnLeft: openOnLeft, context: context.cgContext)
            case .pages: drawPages(in: rect, openOnLeft: openOnLeft, context: context.cgContext)
            }
        }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func drawRim(in rect: CGRect, openOnLeft: Bool, context: CGContext) {
        let shape = HonbakoPrintedBook.cover(openOnLeft: openOnLeft)
            .path(in: rect.insetBy(dx: 0.375, dy: 0.375))
        context.addPath(shape.cgPath)
        context.setLineWidth(0.75)
        context.replacePathWithStrokedPath()
        context.clip()
        let colors = [UIColor.white.withAlphaComponent(0.32).cgColor, UIColor.white.withAlphaComponent(0.08).cgColor,
                      UIColor.black.withAlphaComponent(0.35).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors,
                                        locations: [0, 0.45, 1]) else { return }
        let start = CGPoint(x: openOnLeft ? rect.maxX : rect.minX, y: rect.minY)
        let end = CGPoint(x: openOnLeft ? rect.minX : rect.maxX, y: rect.maxY)
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
    }

    private static func drawPages(in rect: CGRect, openOnLeft: Bool, context: CGContext) {
        let block = UIBezierPath(roundedRect: rect, cornerRadius: 1)
        context.saveGState()
        context.addPath(block.cgPath)
        context.clip()
        let colors = [UIColor(red: 0.78, green: 0.75, blue: 0.68, alpha: 1).cgColor,
                      UIColor(red: 0.55, green: 0.52, blue: 0.47, alpha: 1).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: openOnLeft ? rect.maxX : rect.minX, y: 0),
                                       end: CGPoint(x: openOnLeft ? rect.minX : rect.maxX, y: 0), options: [])
        }
        context.setStrokeColor(UIColor.black.withAlphaComponent(0.12).cgColor)
        context.setLineWidth(0.25)
        var x = rect.minX + 0.6
        while x < rect.maxX {
            context.move(to: CGPoint(x: x, y: rect.minY))
            context.addLine(to: CGPoint(x: x, y: rect.maxY))
            x += 0.7
        }
        context.strokePath()
        context.restoreGState()
    }
}

extension View {
    func honbakoPrintedBook(manga: HonbakoKit.Manga) -> some View { modifier(HonbakoPrintedBook(manga: manga)) }
}
