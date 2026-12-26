import Accelerate
import CoreImage
import Nuke
import UIKit

struct DownsampleProcessor: ImageProcessing {
    let size: CGSize
    let scaleFactor: CGFloat

    @MainActor
    init(width: CGFloat, scaleFactor: CGFloat? = nil) {
        self.init(size: CGSize(width: width, height: .infinity), scaleFactor: scaleFactor)
    }

    @MainActor
    init(size: CGSize, scaleFactor: CGFloat? = nil) {
        self.size = size
        self.scaleFactor = scaleFactor ?? UIScreen.main.scale
    }

    var identifier: String {
        "com.honbako.downsample(\(size.width)x\(size.height)@\(scaleFactor))"
    }

    func process(_ image: PlatformImage) -> PlatformImage? {
        let ratio = min(size.width / image.size.width, size.height / image.size.height)
        guard ratio < 1 else { return image }

        let longestSide = max((image.size.width * ratio).rounded(), (image.size.height * ratio).rounded())
        guard let bitmap = image.cgImage ?? image.ciImage.flatMap({ CIContext().createCGImage($0, from: $0.extent) }),
              let reduced = Self.reduce(bitmap, longestSide: Int((longestSide * scaleFactor).rounded()))
        else { return nil }
        let page = UIImage(cgImage: reduced, scale: scaleFactor, orientation: image.imageOrientation)
        HonbakoPageBitmap.markDrawn(page)
        return page
    }

    static func reduce(_ image: CGImage, longestSide limit: Int) -> CGImage? {
        var image = image
        var halvings = 0
        while max(image.width, image.height) >> (halvings + 1) > limit { halvings += 1 }
        if halvings > 0 {
            guard let half = halved(image, times: halvings) else { return nil }
            image = half
        }
        let longest = max(image.width, image.height)
        let ratio = min(1, Double(Float(max(1, limit)) / Float(longest)))
        func side(_ length: Int) -> Int { max(1, Int((Double(length) * ratio).rounded(.toNearestOrEven))) }
        guard let canvas = canvas(for: image, width: side(image.width), height: side(image.height)) else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        return canvas.makeImage()
    }

    private static func halved(_ image: CGImage, times: Int) -> CGImage? {
        guard let whole = canvas(for: image, width: image.width, height: image.height),
              let half = canvas(for: image, width: max(1, image.width >> times), height: max(1, image.height >> times)),
              let from = whole.data, let to = half.data else { return nil }
        whole.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var source = vImage_Buffer(data: from, height: vImagePixelCount(min(whole.height, half.height << times)),
                                   width: vImagePixelCount(min(whole.width, half.width << times)), rowBytes: whole.bytesPerRow)
        var target = vImage_Buffer(data: to, height: vImagePixelCount(half.height), width: vImagePixelCount(half.width),
                                   rowBytes: half.bytesPerRow)
        let flags = vImage_Flags(kvImageHighQualityResampling)
        let result = whole.bitsPerPixel == 8 ? vImageScale_Planar8(&source, &target, nil, flags)
            : vImageScale_ARGB8888(&source, &target, nil, flags)
        return result == kvImageNoError ? half.makeImage() : nil
    }

    private static func canvas(for image: CGImage, width: Int, height: Int) -> CGContext? {
        let own = image.colorSpace.flatMap { $0.supportsOutput && !CGColorSpaceUsesExtendedRange($0) ? $0 : nil }
        func canvas(_ space: CGColorSpace, _ info: UInt32) -> CGContext? {
            let bytesPerRow = HonbakoPageBitmap.bytesPerRow(width: width, bytesPerPixel: space.model == .monochrome ? 1 : 4)
            return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: space, bitmapInfo: info)
        }
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        if isOpaque, image.colorSpace?.model == .monochrome,
           let grey = canvas(own ?? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, CGImageAlphaInfo.none.rawValue) { return grey }
        let info = (isOpaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        if let own, own.model == .rgb, let drawn = canvas(own, info) { return drawn }
        let isWide = image.colorSpace?.isWideGamutRGB == true
        return canvas(CGColorSpace(name: isWide ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!, info)
    }
}
