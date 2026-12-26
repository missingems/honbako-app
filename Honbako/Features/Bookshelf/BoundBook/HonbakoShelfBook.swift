import HonbakoKit
import SwiftUI
import UIKit

struct HonbakoShelfBook: ViewModifier {
    let book: HonbakoBook
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    nonisolated static let clothShare: CGFloat = 0.107
    nonisolated static func margin(_ height: CGFloat) -> UIEdgeInsets {
        let side = max(24, (height * 0.12).rounded(.up)); return UIEdgeInsets(top: 10, left: side, bottom: max(20, (height * 0.09).rounded(.up)), right: side)
    }

    func body(content: Content) -> some View {
        let binding = HonbakoBoundBook.binding(of: book), pages = HonbakoBoundBook.pages(of: book) / 40 * 40
        let onRight = HonbakoBoundBook.spineOnRight(book), leading = onRight == (direction == .rightToLeft)
        HonbakoClothMargins(share: binding == .hardback ? Self.clothShare : 0, onLeading: leading,
                           keepsHeight: dynamicTypeSize.isAccessibilitySize) {
            content
                .overlay { HonbakoSpineShade(onRight: onRight, isCreased: binding == .paperback) }
                .clipShape(Self.cover(binding, openOnLeading: !leading))
                .background {
                    GeometryReader { geometry in
                        HonbakoShelfBookBody(book: book, shape: Shape(size: geometry.size, binding: binding, pages: pages,
                                                                      onRight: onRight, dark: scheme == .dark, scale: scale))
                    }
                }
        }
    }

    static func cover(_ binding: HonbakoBoundBook.Binding, openOnLeading: Bool) -> UnevenRoundedRectangle {
        let r: CGFloat = binding == .hardback ? 3.5 : 2
        return openOnLeading ? UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r) : UnevenRoundedRectangle(bottomTrailingRadius: r, topTrailingRadius: r)
    }

    struct Shape: Hashable {
        let size: CGSize, binding: HonbakoBoundBook.Binding, pages: Int, onRight: Bool, dark: Bool, scale: CGFloat

        init(size: CGSize, binding: HonbakoBoundBook.Binding, pages: Int, onRight: Bool, dark: Bool, scale: CGFloat) {
            self.size = CGSize(width: (size.width * 2).rounded() / 2, height: (size.height * 2).rounded() / 2)
            self.binding = binding; self.pages = pages; self.onRight = onRight; self.dark = dark; self.scale = scale
        }
    }

    struct Key: Hashable {
        let shape: Shape, cloth: SIMD3<Float>

        init(_ shape: Shape, tint: HonbakoCoverTint?) {
            self.shape = shape
            cloth = HonbakoBoundBook.Colours(for: shape.binding == .hardback ? tint : nil).cloth
        }
    }
}

private struct HonbakoShelfBookBody: View {
    let book: HonbakoBook
    let shape: HonbakoShelfBook.Shape
    private final class Shown: ObservableObject { var picture: UIImage? }
    @StateObject private var shown = Shown()
    @State private var tint: HonbakoCoverTint?
    @State private var knowsTint = false

    var body: some View {
        let known = shape.binding == .hardback && !knowsTint ? HonbakoCoverTintCache.shared.known(for: book) : .ready(tint)
        let key = HonbakoShelfBook.Key(shape, tint: known.tint)
        let picture = HonbakoShelfPress.shared.known(key) ?? shown.picture
        let _ = shown.picture = picture
        Color.clear
            .overlay {
                if let picture {
                    let margin = HonbakoShelfBook.margin(shape.size.height)
                    Image(uiImage: picture).resizable()
                        .padding(EdgeInsets(top: -margin.top, leading: -margin.left, bottom: -margin.bottom, trailing: -margin.right))
                        .flipsForRightToLeftLayoutDirection(false)
                        .accessibilityHidden(true)
                }
            }
            .task(id: "\(book.id)|\(book.coverURL?.absoluteString ?? "")") {
                guard shape.binding == .hardback, case .ready(let found) = await HonbakoCoverTintCache.shared.tint(arrivingFor: book) else { return }
                tint = found
                knowsTint = true
            }
            .task(id: key) {
                guard shape.size.width > 20, shape.size.height > 20 else { return }
                if known == .pending, HonbakoShelfPress.shared.known(key) == nil {
                    try? await Task.sleep(for: .milliseconds(250)); guard !Task.isCancelled else { return }
                }
                guard let made = await HonbakoShelfPress.shared.make(key), !Task.isCancelled, shown.picture !== made else { return }
                shown.objectWillChange.send()
                shown.picture = made
            }
    }
}

struct HonbakoClothMargins: Layout {
    let share: CGFloat
    let onLeading: Bool
    var keepsHeight = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let print = subviews.first else { return .zero }
        let size = print.sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 * (1 - share) },
                                                       height: proposal.height.map { keepsHeight ? $0 * (1 - share) : $0 }))
        return CGSize(width: size.width / (1 - share), height: keepsHeight ? size.height / (1 - share) : size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let above = keepsHeight ? bounds.height * share : 0
        subviews.first?.place(at: CGPoint(x: bounds.minX + (onLeading ? bounds.width * share : 0), y: bounds.minY + above),
                              proposal: ProposedViewSize(width: bounds.width * (1 - share), height: bounds.height - above))
    }
}

struct HonbakoSpineShade: View {
    let onRight: Bool
    var isCreased = true

    var body: some View {
        if let strip = isCreased ? Self.crease : Self.lap {
            Image(uiImage: strip).resizable()
                .frame(width: isCreased ? 15 : 7)
                .scaleEffect(x: onRight ? -1 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onRight ? .trailing : .leading)
                .environment(\.layoutDirection, .leftToRight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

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

@MainActor
final class HonbakoShelfPress {
    static let shared = HonbakoShelfPress()

    private final class CacheKey: NSObject {
        let key: HonbakoShelfBook.Key
        init(_ key: HonbakoShelfBook.Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? CacheKey)?.key == key }
    }

    private let made: NSCache<CacheKey, UIImage> = { let c = NSCache<CacheKey, UIImage>(); c.countLimit = 160; c.totalCostLimit = 90 * 1024 * 1024; return c }()
    private var running: [HonbakoShelfBook.Key: Task<UIImage?, Never>] = [:]

    func known(_ key: HonbakoShelfBook.Key) -> UIImage? { made.object(forKey: CacheKey(key)) }

    func make(_ key: HonbakoShelfBook.Key) async -> UIImage? {
        if let known = known(key) { return known }
        if let task = running[key] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { await Self.draw(key) }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image { made.setObject(image, forKey: CacheKey(key), cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4)) }
        return image
    }

    nonisolated private static func draw(_ key: HonbakoShelfBook.Key) async -> UIImage? {
        let shape = key.shape, print = shape.size
        let margin = HonbakoShelfBook.margin(print.height), size = CGSize(width: print.width + margin.left + margin.right, height: print.height + margin.top + margin.bottom)
        let book = HonbakoBoundBook(binding: shape.binding, art: print, pages: shape.pages, spineOnRight: shape.onRight)
        return await HonbakoBoundBookRenderer.shared?.picture(of: book, cloth: key.cloth, size: size,
            center: CGPoint(x: (margin.left - margin.right) / 2, y: (margin.bottom - margin.top) / 2), scale: shape.scale, dark: shape.dark)
            .map { UIImage(cgImage: $0, scale: shape.scale, orientation: .up) }
    }
}
