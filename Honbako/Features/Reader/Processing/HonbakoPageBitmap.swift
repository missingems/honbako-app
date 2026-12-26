import Accelerate
import ObjectiveC
import UIKit

enum HonbakoPageBitmap {
    static func displayReady(_ image: UIImage, cacheIdentity: String? = nil) -> UIImage {
        if image.images == nil, let bitmap = image.cgImage, isDrawn(image), let data = bitmap.dataProvider?.data,
           let memory = CFDataGetBytePtr(data), CFDataGetLength(data) >= bitmap.bytesPerRow * bitmap.height {
            withExtendedLifetime(data) {
                let pixels = Pixels(bitmap, at: memory)
                _ = HonbakoPreparedPageEdges.prepare(image: image, cacheIdentity: cacheIdentity) { pixels?.edge(at: $0) }
            }
            return image
        }
        guard image.images == nil, let source = image.cgImage, let context = decoded(source), let bitmap = context.makeImage() else {
            _ = HonbakoPreparedPageEdges.prepare(image: image, cacheIdentity: cacheIdentity)
            return image
        }
        let page = UIImage(cgImage: bitmap, scale: image.scale, orientation: image.imageOrientation)
        withExtendedLifetime(context) {
            let pixels = Pixels(context)
            _ = HonbakoPreparedPageEdges.prepare(image: page, cacheIdentity: cacheIdentity) { pixels?.edge(at: $0) }
        }
        return page
    }

    nonisolated(unsafe) private static var drawnKey: UInt8 = 0

    static func markDrawn(_ image: UIImage) {
        objc_setAssociatedObject(image, &drawnKey, true, .OBJC_ASSOCIATION_RETAIN)
    }

    private static func isDrawn(_ image: UIImage) -> Bool { objc_getAssociatedObject(image, &drawnKey) != nil }

    private static func decoded(_ image: CGImage) -> CGContext? {
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let plain = CGColorSpaceCreateDeviceRGB()
        let space = image.colorSpace ?? plain
        if space.model == .monochrome,
           let context = context(for: image, space: space, bytesPerPixel: isOpaque ? 1 : 2,
                                 info: (isOpaque ? CGImageAlphaInfo.none : .premultipliedLast).rawValue) {
            context.draw(image, in: frame)
            return context
        }
        let shown = (isOpaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = (space.model == .rgb ? context(for: image, space: space, bytesPerPixel: 4, info: shown) : nil)
                ?? context(for: image, space: plain, bytesPerPixel: 4, info: shown),
              let redFirst = CGContext(data: context.data, width: context.width, height: context.height, bitsPerComponent: 8,
                                       bytesPerRow: context.bytesPerRow, space: context.colorSpace ?? plain,
                                       bitmapInfo: (isOpaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
        else { return nil }
        redFirst.draw(image, in: frame)
        redFirst.flush()
        var pixels = vImage_Buffer(data: context.data, height: vImagePixelCount(context.height),
                                   width: vImagePixelCount(context.width), rowBytes: context.bytesPerRow)
        guard vImagePermuteChannels_ARGB8888(&pixels, &pixels, [2, 1, 0, 3], vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }
        return context
    }

    private static func context(for image: CGImage, space: CGColorSpace, bytesPerPixel: Int, info: UInt32) -> CGContext? {
        CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow(width: image.width, bytesPerPixel: bytesPerPixel), space: space, bitmapInfo: info)
    }

    static func bytesPerRow(width: Int, bytesPerPixel: Int) -> Int { (width * bytesPerPixel + 63) & ~63 }

    private struct Pixels {
        let memory: UnsafeRawPointer
        let width: Int, height: Int, bytesPerRow: Int, bitsPerPixel: Int
        let space: CGColorSpace, info: CGBitmapInfo

        init?(_ context: CGContext) {
            guard let memory = context.data, let space = context.colorSpace else { return nil }
            self.memory = UnsafeRawPointer(memory)
            (width, height, bytesPerRow, bitsPerPixel) = (context.width, context.height, context.bytesPerRow, context.bitsPerPixel)
            (self.space, info) = (space, context.bitmapInfo)
        }

        init?(_ image: CGImage, at memory: UnsafeRawPointer) {
            guard let space = image.colorSpace else { return nil }
            self.memory = memory
            (width, height, bytesPerRow, bitsPerPixel) = (image.width, image.height, image.bytesPerRow, image.bitsPerPixel)
            (self.space, info) = (space, image.bitmapInfo)
        }

        func edge(at rect: CGRect) -> CGImage? {
            let rect = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
            guard !rect.isEmpty else { return nil }
            let bytesPerPixel = bitsPerPixel / 8, length = Int(max(rect.width, rect.height))
            let step = rect.height > rect.width ? bytesPerRow : bytesPerPixel
            let first = memory.advanced(by: Int(rect.minY) * bytesPerRow + Int(rect.minX) * bytesPerPixel)
            var pixels = Data(count: length * bytesPerPixel)
            pixels.withUnsafeMutableBytes { row in
                guard let row = row.baseAddress else { return }
                for index in 0..<length {
                    row.advanced(by: index * bytesPerPixel).copyMemory(from: first.advanced(by: index * step), byteCount: bytesPerPixel)
                }
            }
            guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
            return CGImage(width: length, height: 1, bitsPerComponent: 8, bitsPerPixel: bitsPerPixel,
                           bytesPerRow: length * bytesPerPixel, space: space, bitmapInfo: info,
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}
