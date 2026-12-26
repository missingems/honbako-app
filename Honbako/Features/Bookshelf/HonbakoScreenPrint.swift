import Accelerate
import CoreGraphics
import CoreVideo
import IOSurface
import ObjectiveC
import UIKit

enum HonbakoScreenPrint {
    private final class Box {
        let surface: IOSurface
        var flight: CGImage?
        init(_ surface: IOSurface) { self.surface = surface }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var boxKey: UInt8 = 0

    static func image(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4,
                                                   .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        surface.lock(options: [], seed: nil)
        guard let context = CGContext(data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: surface.bytesPerRow, space: space, bitmapInfo: info.rawValue) else {
            surface.unlock(options: [], seed: nil)
            return nil
        }
        draw(context)
        context.flush()
        surface.unlock(options: [], seed: nil)
        if let name = space.copyPropertyList() { IOSurfaceSetValue(surface, kIOSurfaceColorSpace, name) }
        guard let provider = CGDataProvider(dataInfo: Unmanaged.passRetained(surface).toOpaque(), data: surface.baseAddress,
                                            size: surface.bytesPerRow * height, releaseData: { info, _, _ in
            if let info { Unmanaged<IOSurface>.fromOpaque(info).release() }
        }), let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: surface.bytesPerRow,
                                space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true,
                                intent: .defaultIntent) else { return nil }
        objc_setAssociatedObject(image, &boxKey, Box(surface), .OBJC_ASSOCIATION_RETAIN)
        return image
    }

    private static func box(of image: CGImage) -> Box? { objc_getAssociatedObject(image, &boxKey) as? Box }

    static func surface(of image: CGImage) -> IOSurface? {
        if let box = box(of: image) { return box.surface }
        return copy(of: image).flatMap { copy in box(of: copy)?.surface }
    }

    static func copy(of image: CGImage) -> CGImage? {
        self.image(width: image.width, height: image.height) { context in
            context.interpolationQuality = .none
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    static let flightPixelSize: CGFloat = 1600

    static func madeFlight(of image: CGImage) -> CGImage? {
        if CGFloat(max(image.width, image.height)) <= flightPixelSize { return image }
        return box(of: image).flatMap { box in lock.withLock { box.flight } }
    }

    static func flight(of image: CGImage) -> CGImage {
        let scale = flightPixelSize / CGFloat(max(1, max(image.width, image.height)))
        guard scale < 1 else { return image }
        if let made = madeFlight(of: image) { return made }
        let size = CGSize(width: (CGFloat(image.width) * scale).rounded(), height: (CGFloat(image.height) * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let made = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }.cgImage ?? image
        if let box = box(of: image) { lock.withLock { box.flight = made } }
        return made
    }

    static func sampled(_ image: CGImage, over rect: CGRect, within canvas: CGRect) -> (image: CGImage, frame: CGRect)? {
        guard rect.width > 0, rect.height > 0, image.width > 0, image.height > 0,
              image.colorSpace?.isWideGamutRGB != true, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let left = max(Int(canvas.minX), Int((rect.minX - 0.5).rounded(.up))), right = min(Int(canvas.maxX), Int((rect.maxX - 0.5).rounded(.up)))
        let top = max(Int(canvas.minY), Int((rect.minY - 0.5).rounded(.up))), bottom = min(Int(canvas.maxY), Int((rect.maxY - 0.5).rounded(.up)))
        let width = right - left, height = bottom - top
        guard width > 0, height > 0 else { return nil }
        let sourceWidth = image.width, sourceHeight = image.height
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let source = CGContext(data: nil, width: sourceWidth, height: sourceHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: info),
              let result = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: info),
              let from = source.data, let to = result.data else { return nil }
        source.interpolationQuality = .none
        source.setBlendMode(.copy)
        source.draw(image, in: CGRect(x: 0, y: 0, width: sourceWidth, height: sourceHeight))
        let across = (0..<width).map { x -> Float in
            let at = (CGFloat(left + x) + 0.5 - rect.minX) / rect.width * CGFloat(sourceWidth) - 0.5
            return Float(min(CGFloat(sourceWidth - 1), max(0, at)))
        }
        let sourceRow = source.bytesPerRow, resultRow = result.bytesPerRow
        let bands = min(height, 16)
        nonisolated(unsafe) let pixels = from, made = to
        DispatchQueue.concurrentPerform(iterations: bands) { band in
            var above = [Float](repeating: 0, count: sourceWidth), below = above
            var row = [Float](repeating: 0, count: sourceWidth + 1), blended = [Float](repeating: 0, count: width)
            for y in height * band / bands..<height * (band + 1) / bands {
                let at = min(CGFloat(sourceHeight - 1), max(0, (CGFloat(top + y) + 0.5 - rect.minY) / rect.height * CGFloat(sourceHeight) - 0.5))
                let first = Int(at), second = min(sourceHeight - 1, first + 1)
                var share = Float(at - CGFloat(first))
                let upper = pixels.advanced(by: first * sourceRow).assumingMemoryBound(to: UInt8.self)
                let lower = pixels.advanced(by: second * sourceRow).assumingMemoryBound(to: UInt8.self)
                let line = made.advanced(by: y * resultRow).assumingMemoryBound(to: UInt8.self)
                for channel in 0..<4 {
                    vDSP_vfltu8(upper + channel, 4, &above, 1, vDSP_Length(sourceWidth))
                    vDSP_vfltu8(lower + channel, 4, &below, 1, vDSP_Length(sourceWidth))
                    vDSP_vintb(above, 1, below, 1, &share, &row, 1, vDSP_Length(sourceWidth))
                    row[sourceWidth] = row[sourceWidth - 1]
                    vDSP_vlint(row, across, 1, &blended, 1, vDSP_Length(width), vDSP_Length(sourceWidth + 1))
                    vDSP_vfixru8(blended, 1, line + channel, 4, vDSP_Length(width))
                }
            }
        }
        return result.makeImage().map { ($0, CGRect(x: left, y: top, width: width, height: height)) }
    }
}
