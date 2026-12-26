import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import os

@MainActor
final class HonbakoPanelLayoutCache {
    static let shared = HonbakoPanelLayoutCache()

    private final class Entry {
        let layout: HonbakoPanelLayout
        init(_ layout: HonbakoPanelLayout) { self.layout = layout }
    }

    private let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 400
        return cache
    }()
    private var running: [String: Task<HonbakoPanelLayout, Never>] = [:]

    func cached(_ key: String) -> HonbakoPanelLayout? { cache.object(forKey: key as NSString)?.layout }

    private final class Backdrop {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let backdrops: NSCache<NSString, Backdrop> = {
        let cache = NSCache<NSString, Backdrop>()
        cache.countLimit = 6
        return cache
    }()

    func backdrop(for key: String, image: CGImage) async -> CGImage? {
        if let hit = backdrops.object(forKey: key as NSString) { return hit.image }
        let made = await Task.detached(priority: .userInitiated) { HonbakoPanelImages.focusBackdrop(of: image) }.value
        if let made { backdrops.setObject(Backdrop(made), forKey: key as NSString) }
        return made
    }

    func layout(for key: String, image: CGImage, rightToLeft: Bool) async -> HonbakoPanelLayout {
        let fullKey = "\(key)|\(rightToLeft ? "rtl" : "ltr")"
        if let hit = cached(fullKey) { return hit }
        if let task = running[fullKey] { return await task.value }
        let task = Task.detached(priority: .userInitiated) {
            let start = ContinuousClock.now
            let panels = HonbakoPanelDetector.detect(in: image, rightToLeft: rightToLeft)
            let layout = HonbakoPanelLayout(panels: panels, bubbles: HonbakoPanelBubbles.find(in: image, panels: panels))
            HonbakoPanelImages.log.info("panels \(panels.count), bubbles \(layout.bubbles.joined().count) in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])))")
            return layout
        }
        running[fullKey] = task
        let layout = await task.value
        running[fullKey] = nil
        cache.setObject(Entry(layout), forKey: fullKey as NSString)
        return layout
    }
}

enum HonbakoPanelImages {
    static let log = os.Logger(subsystem: "com.missingems.honbako", category: "PanelFlow")

    private static let context = CIContext(options: [.cacheIntermediates: false])

    private final class Decoded {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    nonisolated(unsafe) private static let decoded: NSCache<NSURL, Decoded> = {
        let cache = NSCache<NSURL, Decoded>()
        cache.countLimit = 3
        return cache
    }()

    nonisolated static let sourceDecodeLimit = 4096

    nonisolated static func sourceImage(file: URL?, shown: CGImage) -> CGImage {
        guard let file, file.isFileURL else { return shown }
        let image: CGImage
        if let hit = decoded.object(forKey: file as NSURL) {
            image = hit.image
        } else {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int else { return shown }
            let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
            guard orientation == 1, isSamePicture(width: width, height: height, as: shown) else { return shown }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: false,
                kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), sourceDecodeLimit),
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let made = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return shown }
            decoded.setObject(Decoded(made), forKey: file as NSURL)
            image = made
        }
        guard isSamePicture(width: image.width, height: image.height, as: shown), image.width > shown.width else { return shown }
        log.info("source \(image.width)x\(image.height) for shown \(shown.width)x\(shown.height)")
        return image
    }

    nonisolated static func isSamePicture(width: Int, height: Int, as shown: CGImage) -> Bool {
        guard width > 0, height > 0, shown.width > 0, shown.height > 0 else { return false }
        let scale = Double(width) / Double(shown.width)
        let expected = Double(shown.height) * scale
        return abs(expected - Double(height)) <= max(1, 0.5 * scale + 0.5)
    }

    nonisolated static func copied(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    nonisolated static func focusBackdrop(of page: CGImage) -> CGImage? {
        let start = ContinuousClock.now
        let longSide = CGFloat(max(page.width, page.height))
        let reduce = min(1, 640 / longSide)
        let input = CIImage(cgImage: page).transformed(by: CGAffineTransform(scaleX: reduce, y: reduce))
        let extent = input.extent.integral
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = Float(max(extent.width, extent.height) / 200)
        let tone = CIFilter.colorControls()
        tone.inputImage = blur.outputImage?.cropped(to: extent)
        tone.saturation = 0.85
        let dim = CIFilter.exposureAdjust()
        dim.inputImage = tone.outputImage
        dim.ev = -0.25
        guard let output = dim.outputImage,
              let result = context.createCGImage(output, from: extent, format: .RGBA8,
                                                 colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        log.info("focus backdrop \(Int(extent.width))x\(Int(extent.height)) in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])))")
        return result
    }

    nonisolated static func focusMask(around parts: [CGRect], imageSize: CGSize, ramp: CGFloat = 0.3,
                                      smoother: Bool = true, inverted: Bool = false) -> CGImage? {
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let width = 96, height = max(8, Int((96 * imageSize.height / imageSize.width).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let aspect = imageSize.height / imageSize.width
        for row in 0..<height {
            let y = (CGFloat(row) + 0.5) / CGFloat(height)
            for column in 0..<width {
                let x = (CGFloat(column) + 0.5) / CGFloat(width)
                var nearest = CGFloat.infinity
                for part in parts {
                    let dx = max(part.minX - x, 0, x - part.maxX), dy = max(part.minY - y, 0, y - part.maxY) * aspect
                    nearest = min(nearest, dx * dx + dy * dy)
                }
                let t = min(1, nearest.squareRoot() / ramp)
                let eased = smoother ? t * t * t * (t * (6 * t - 15) + 10) : t * t * (3 - 2 * t)
                data[(row * width + column) * 4 + 3] = UInt8(((inverted ? 1 - eased : eased) * 255).rounded())
            }
        }
        return context.makeImage()
    }

    nonisolated static func crispPanel(_ panel: CGRect, of source: CGImage,
                                       targetPixels: CGSize) -> (image: CGImage, unitRect: CGRect)? {
        let width = CGFloat(source.width), height = CGFloat(source.height)
        let crop = CGRect(x: panel.minX * width, y: panel.minY * height,
                          width: panel.width * width, height: panel.height * height).integral
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard crop.width >= 4, crop.height >= 4, let cropped = source.cropping(to: crop) else { return nil }
        let unitRect = CGRect(x: crop.minX / width, y: crop.minY / height, width: crop.width / width, height: crop.height / height)
        let scale = min(targetPixels.width / crop.width, targetPixels.height / crop.height)
        guard scale > 1.05 else { return copied(cropped).map { ($0, unitRect) } }
        let start = ContinuousClock.now
        let input = CIImage(cgImage: cropped)
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = input
        lanczos.scale = Float(min(scale, 4))
        lanczos.aspectRatio = 1
        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = lanczos.outputImage
        sharpen.sharpness = 0.35
        sharpen.radius = Float(min(scale, 4)) * 0.8
        guard let output = sharpen.outputImage else { return copied(cropped).map { ($0, unitRect) } }
        let extent = CGRect(origin: .zero, size: CGSize(width: (crop.width * CGFloat(lanczos.scale)).rounded(.down),
                                                         height: (crop.height * CGFloat(lanczos.scale)).rounded(.down)))
        let result = context.createCGImage(output, from: extent, format: .RGBA8,
                                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let elapsed = ContinuousClock.now - start
        log.info("upscaled \(Int(crop.width))x\(Int(crop.height)) by \(String(format: "%.2f", scale)) in \(elapsed.formatted(.units(allowed: [.milliseconds])))")
        return result.map { ($0, unitRect) }
    }
}
