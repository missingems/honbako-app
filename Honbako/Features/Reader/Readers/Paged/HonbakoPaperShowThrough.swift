import UIKit

enum HonbakoPaperShowThrough {
    static let strength: CGFloat = 0.05
    static let width = 120

    static func ghost(of image: CGImage, crop: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> CGImage? {
        let source = CGRect(x: crop.minX * CGFloat(image.width), y: crop.minY * CGFloat(image.height),
                            width: crop.width * CGFloat(image.width), height: crop.height * CGFloat(image.height)).integral
        guard source.width >= 1, source.height >= 1, let part = image.cropping(to: source) else { return nil }
        let width = min(Self.width, max(1, part.width))
        let height = max(1, Int((CGFloat(width) * CGFloat(part.height) / CGFloat(part.width)).rounded()))
        guard let gray = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        gray.setFillColor(gray: 1, alpha: 1)
        gray.fill(CGRect(x: 0, y: 0, width: width, height: height))
        gray.interpolationQuality = .medium
        gray.translateBy(x: CGFloat(width), y: 0)
        gray.scaleBy(x: -1, y: 1)
        gray.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = gray.data else { return nil }
        let luminance = data.bindMemory(to: UInt8.self, capacity: width * height)
        var ink = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                var sum: Float = 0, count: Float = 0
                for dy in -1...1 {
                    let row = y + dy
                    guard row >= 0, row < height else { continue }
                    for dx in -1...1 {
                        let column = x + dx
                        guard column >= 0, column < width else { continue }
                        sum += 255 - Float(luminance[row * width + column])
                        count += 1
                    }
                }
                ink[y * width + x] = sum / count
            }
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let scale = Float(strength)
        for index in 0..<(width * height) {
            bytes[index * 4 + 3] = UInt8(min(255, max(0, (ink[index] * scale).rounded())))
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static let coverStrength: CGFloat = 0.08
    static let coverSaturation: CGFloat = 0.45
    static let coverGhostWidth = 44

    static func coverGhost(of image: CGImage, dark: Bool = false) -> CGImage? {
        guard image.width > 0, image.height > 0 else { return nil }
        let width = min(coverGhostWidth, image.width)
        let height = max(1, Int((CGFloat(width) * CGFloat(image.height) / CGFloat(image.width)).rounded()))
        let bytesPerRow = width * 4
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .medium
        context.translateBy(x: CGFloat(width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        let strength = Float(coverStrength) * (dark ? 0.5 : 1)
        let saturation = Float(coverSaturation)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for index in 0..<(width * height) {
            let red = Float(pixels[index * 4]) / 255, green = Float(pixels[index * 4 + 1]) / 255
            let blue = Float(pixels[index * 4 + 2]) / 255
            let luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            let ink = (luma + (red - luma) * saturation, luma + (green - luma) * saturation,
                       luma + (blue - luma) * saturation)
            let darkest = min(ink.0, ink.1, ink.2)
            bytes[index * 4] = UInt8(max(0, min(255, (strength * (ink.0 - darkest) * 255).rounded())))
            bytes[index * 4 + 1] = UInt8(max(0, min(255, (strength * (ink.1 - darkest) * 255).rounded())))
            bytes[index * 4 + 2] = UInt8(max(0, min(255, (strength * (ink.2 - darkest) * 255).rounded())))
            bytes[index * 4 + 3] = UInt8(max(0, min(255, (strength * (1 - darkest) * 255).rounded())))
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func coverGhostFrame(in bounds: CGRect, coverAspect: CGFloat, rightToLeft: Bool) -> CGRect {
        let width = bounds.height * max(0.01, coverAspect)
        return CGRect(x: rightToLeft ? bounds.minX : bounds.maxX - width, y: bounds.minY,
                      width: width, height: bounds.height)
    }

    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cgImage = image.cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(1, image.scale)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }.cgImage
    }
}

final class HonbakoPaperShowThroughView: UIImageView {
    private var sourceImage: UIImage?
    private var sourceCrop: CGRect?
    private var sourceSize: CGSize?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleToFill
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.magnificationFilter = .linear
        layer.minificationFilter = .linear
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func show(_ page: UIImage?, crop: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), animated: Bool) {
        guard page !== sourceImage || crop != sourceCrop else { return }
        sourceImage = page
        sourceCrop = crop
        sourceSize = page.map { CGSize(width: $0.size.width * crop.width, height: $0.size.height * crop.height) }
        let next = page.flatMap { Self.ghost(of: $0, crop: crop) }
        if animated, window != nil, (image == nil) != (next == nil) {
            UIView.transition(with: self, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.image = next
            }
        } else {
            image = next
        }
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    private struct RecentGhost {
        weak var page: UIImage?
        let crop: CGRect
        let ghost: UIImage
    }
    private static var recentGhosts: [RecentGhost] = []

    private static func ghost(of page: UIImage, crop: CGRect) -> UIImage? {
        recentGhosts.removeAll { $0.page == nil }
        if let index = recentGhosts.firstIndex(where: { $0.page === page && $0.crop == crop }) {
            let hit = recentGhosts.remove(at: index)
            recentGhosts.append(hit)
            return hit.ghost
        }
        guard let ghost = HonbakoPaperShowThrough.upright(page).flatMap({ HonbakoPaperShowThrough.ghost(of: $0, crop: crop) })
        else { return nil }
        let image = UIImage(cgImage: ghost)
        recentGhosts.append(RecentGhost(page: page, crop: crop, ghost: image))
        if recentGhosts.count > 6 { recentGhosts.removeFirst(recentGhosts.count - 6) }
        return image
    }

    var isInSight: Bool {
        guard window != nil else { return false }
        var view: UIView? = self
        while let current = view {
            if current.isHidden || current.alpha < 0.01 { return false }
            view = current.superview
        }
        return true
    }

    func fit(in bounds: CGRect) {
        guard let size = sourceSize, size.width > 0, size.height > 0 else { frame = bounds; return }
        let fitted = ReaderPageSizingGeometry.aspectFitFrame(imageSize: size, in: bounds)
        if frame != fitted { frame = fitted }
    }
}
