@testable import Honbako
import Foundation
import HonbakoKit
import ImageIO
import Nuke
import Testing
import UIKit

@Suite(.serialized)
struct HonbakoPageProcessorContractTests {
    @Test("Downsampling never enlarges: an image at or below the target width is returned unchanged")
    func downsampleNoOp() async {
        let image = PageFixture.image(size: CGSize(width: 100, height: 200))
        let same = await DownsampleProcessor(width: 100, scaleFactor: 2)
        let larger = await DownsampleProcessor(width: 300, scaleFactor: 2)
        let box = await Task.detached { (same.process(image), larger.process(image)) }.value
        #expect(box.0 === image)
        #expect(box.1 === image)
    }

    @Test("Downsampling to a width keeps the aspect ratio in points and renders at the given scale")
    func downsampleWidth() async throws {
        let image = PageFixture.image(size: CGSize(width: 400, height: 200))
        let processor = await DownsampleProcessor(width: 100, scaleFactor: 2)
        let output = try #require(await Task.detached { processor.process(image) }.value)
        #expect(output !== image)
        #expect(output.size == CGSize(width: 100, height: 50))
        #expect(output.scale == 2)
        #expect(output.cgImage?.width == 200)
        #expect(output.cgImage?.height == 100)
    }

    @Test("Downsampling to a size uses the smaller of the two ratios")
    func downsampleSize() async throws {
        let image = PageFixture.image(size: CGSize(width: 400, height: 200))
        let processor = await DownsampleProcessor(size: CGSize(width: 100, height: 100), scaleFactor: 1)
        let output = try #require(await Task.detached { processor.process(image) }.value)
        #expect(output.size == CGSize(width: 100, height: 50))
        #expect(output.scale == 1)

        let tall = PageFixture.image(size: CGSize(width: 200, height: 400))
        let byHeight = await DownsampleProcessor(size: CGSize(width: 150, height: 100), scaleFactor: 1)
        let fitted = try #require(await Task.detached { byHeight.process(tall) }.value)
        #expect(fitted.size == CGSize(width: 50, height: 100))
    }

    @Test("Downsampling compares point sizes, so a high-scale source is resampled from its pixels")
    func downsampleRetinaSource() async throws {
        let image = PageFixture.image(size: CGSize(width: 200, height: 100), scale: 2)
        let processor = await DownsampleProcessor(width: 100, scaleFactor: 2)
        let output = try #require(await Task.detached { processor.process(image) }.value)
        #expect(output.size == CGSize(width: 100, height: 50))
        #expect(output.cgImage?.width == 200)
    }

    @Test("A display scale above the source's pixels keeps the source pixels and shrinks the point size")
    func downsampleNeverAddsPixels() async throws {
        let image = PageFixture.image(size: CGSize(width: 1000, height: 500))
        let processor = await DownsampleProcessor(width: 800, scaleFactor: 3)
        let output = try #require(await Task.detached { processor.process(image) }.value)
        #expect(output.cgImage?.width == 1000, "The thumbnail cannot exceed the source's pixel size")
        #expect(output.scale == 3)
        #expect(abs(output.size.width - 1000.0 / 3) < 0.5, "So the result is narrower in points than the requested width")
    }

    @Test("Downsampling keeps the source orientation flag")
    func downsampleOrientation() async throws {
        let base = PageFixture.image(size: CGSize(width: 400, height: 200))
        let rotated = UIImage(cgImage: try #require(base.cgImage), scale: 1, orientation: .right)
        let processor = await DownsampleProcessor(width: 50, scaleFactor: 1)
        let output = try #require(await Task.detached { processor.process(rotated) }.value)
        #expect(output.imageOrientation == .right)
    }

    @Test("Downsampled pages have the sizes ImageIO's thumbnails have, to the pixel", arguments: [
        (1000, 1500, 640), (1131, 1600, 393), (1600, 1131, 700), (720, 5000, 360), (2133, 829, 1066), (901, 1277, 250)
    ])
    func downsampleSizes(width: Int, height: Int, target: Int) async throws {
        let image = PageFixture.image(size: CGSize(width: width, height: height))
        let processor = await DownsampleProcessor(width: CGFloat(target), scaleFactor: 1)
        let output = try #require(await Task.detached { processor.process(image) }.value?.cgImage)
        let longest = max(CGFloat(target), (CGFloat(height) * CGFloat(target) / CGFloat(width)).rounded())
        let file = try #require(image.pngData())
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        let thumbnail = try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longest
        ] as CFDictionary))
        #expect(output.width == thumbnail.width && output.height == thumbnail.height,
                "\(output.width)x\(output.height), wanted \(thumbnail.width)x\(thumbnail.height)")
    }

    @Test("Downsampling keeps what is on a page where it is, at any size", arguments: [0.7, 0.3])
    func downsampleContent(ratio: Double) async throws {
        let image = PageFixture.image(size: CGSize(width: 400, height: 600), fill: .white,
                                      rects: [(CGRect(x: 0, y: 0, width: 200, height: 300), .red)])
        let processor = await DownsampleProcessor(width: 400 * ratio, scaleFactor: 1)
        let output = try #require(await Task.detached { processor.process(image) }.value?.cgImage)
        let corner = try #require(PageFixture.pixel(output, x: output.width / 4, y: output.height / 4))
        let opposite = try #require(PageFixture.pixel(output, x: output.width * 3 / 4, y: output.height * 3 / 4))
        #expect(corner.0 > 240 && corner.1 < 15 && corner.2 < 15)
        #expect(opposite.0 > 250 && opposite.1 > 250 && opposite.2 > 250)
    }

    @Test("A grey page stays grey, and is drawn even where it is not made smaller")
    func downsampleGrey() async throws {
        let context = try #require(CGContext(data: nil, width: 300, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        let page = try #require(context.makeImage())
        for limit in [200, 400, 900] {
            let output = try #require(DownsampleProcessor.reduce(page, longestSide: limit))
            #expect(output.height == min(limit, 400))
            #expect(output.bitsPerPixel == 8 && output.colorSpace?.model == .monochrome)
            #expect(output !== page)
        }
    }

    @Test("A page brighter than white, or in other colours no such bitmap can hold, is still drawn", arguments: [
        CGColorSpace.extendedSRGB as String, CGColorSpace.extendedLinearSRGB as String,
        CGColorSpace.extendedDisplayP3 as String, CGColorSpace.extendedGray as String
    ])
    func downsampleExtendedRange(name: String) async throws {
        let space = try #require(CGColorSpace(name: name as CFString))
        let isGrey = space.model == .monochrome
        let alpha = isGrey ? CGImageAlphaInfo.none : .noneSkipLast
        let context = try #require(CGContext(data: nil, width: 400, height: 600, bitsPerComponent: 16, bytesPerRow: 0, space: space,
            bitmapInfo: alpha.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: isGrey ? 1 : 0, blue: isGrey ? 1 : 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        let page = UIImage(cgImage: try #require(context.makeImage()))
        for width in [300, 100] {
            let processor = await DownsampleProcessor(width: CGFloat(width), scaleFactor: 1)
            let output = try #require(await Task.detached { processor.process(page) }.value?.cgImage)
            #expect(output.width == width)
            #expect(output.bitsPerPixel == (isGrey ? 8 : 32))
            let middle = try #require(PageFixture.pixel(output, x: width / 2, y: width / 2))
            #expect(middle.0 > 250 && (isGrey ? middle.1 > 250 : middle.1 < 5), "\(middle)")
        }
    }

    @Test("The default scale factor is the main screen's scale")
    @MainActor
    func downsampleDefaultScale() {
        #expect(DownsampleProcessor(width: 100).scaleFactor == UIScreen.main.scale)
        #expect(DownsampleProcessor(size: CGSize(width: 10, height: 10)).scaleFactor == UIScreen.main.scale)
        #expect(DownsampleProcessor(width: 100, scaleFactor: 1.5).scaleFactor == 1.5)
    }

    @Test("Downsample identifiers are equal for equal parameters and differ when size or scale differ")
    @MainActor
    func downsampleIdentifiers() {
        let base = DownsampleProcessor(width: 100, scaleFactor: 2).identifier
        #expect(DownsampleProcessor(width: 100, scaleFactor: 2).identifier == base)
        #expect(DownsampleProcessor(width: 101, scaleFactor: 2).identifier != base)
        #expect(DownsampleProcessor(width: 100, scaleFactor: 3).identifier != base)
        #expect(DownsampleProcessor(size: CGSize(width: 100, height: 100), scaleFactor: 2).identifier != base)
        #expect(DownsampleProcessor(size: CGSize(width: 100, height: 100), scaleFactor: 2).identifier
            == DownsampleProcessor(size: CGSize(width: 100, height: 100), scaleFactor: 2).identifier)
        #expect(!base.isEmpty)
    }

    @Test("The crop scan finds content between white and black margins; the box includes the last content pixel")
    func cropRectScan() throws {
        let image = try PageFixture.bitmap(width: 10, height: 10, fill: (255, 255, 255, 255),
                                           blocks: [(x: 2..<5, y: 3..<7, (128, 128, 128, 255))])
        let rect = try #require(MarginTrimmer.Proof(image)).printed
        #expect(rect == CGRect(x: 2, y: 3, width: 3, height: 4),
                "Rows and columns are counted from the top left; width/height cover the last content pixel")
    }

    @Test("The crop scan divides by the given scale")
    func cropRectScale() throws {
        let image = try PageFixture.bitmap(width: 10, height: 10, fill: (255, 255, 255, 255),
                                           blocks: [(x: 2..<5, y: 3..<7, (128, 128, 128, 255))])
        let rect = try #require(MarginTrimmer.Proof(image, scale: 0.5)).printed
        #expect(rect == CGRect(x: 4, y: 6, width: 6, height: 8))
    }

    @Test("White means every channel above 0xAA and black every channel below 0x05")
    func cropThresholds() throws {
        func found(_ value: UInt8) throws -> Bool {
            let image = try PageFixture.bitmap(width: 4, height: 4, fill: (255, 255, 255, 255),
                                               blocks: [(x: 1..<3, y: 1..<3, (value, value, value, 255))])
            return try #require(MarginTrimmer.Proof(image)).printed != nil
        }
        #expect(try !found(0xAB), "0xAB counts as white margin")
        #expect(try found(0xAA), "0xAA is content")
        #expect(try found(0x05), "0x05 is content")
        let black = try PageFixture.bitmap(width: 4, height: 4, fill: (0, 0, 0, 255),
                                           blocks: [(x: 1..<3, y: 1..<3, (0x04, 0x04, 0x04, 255))])
        #expect(try #require(MarginTrimmer.Proof(black)).printed == nil, "0x04 counts as black margin")
        let red = try PageFixture.bitmap(width: 4, height: 4, fill: (255, 255, 255, 255),
                                         blocks: [(x: 1..<3, y: 1..<3, (255, 0, 0, 255))])
        #expect(try #require(MarginTrimmer.Proof(red)).printed == CGRect(x: 1, y: 1, width: 2, height: 2),
                "A saturated colour is content even though one channel is white")
    }

    @Test("Mid-grey margins are content, so they are never cropped")
    func cropGreyMargin() throws {
        let image = try PageFixture.bitmap(width: 6, height: 6, fill: (128, 128, 128, 255), blocks: [])
        #expect(try #require(MarginTrimmer.Proof(image)).printed == CGRect(x: 0, y: 0, width: 6, height: 6))
    }

    @Test("Fully transparent pixels are margin; translucent white is compared premultiplied and counts as content")
    func cropTransparency() throws {
        let clear = try PageFixture.bitmap(width: 6, height: 6, fill: (0, 0, 0, 0),
                                           blocks: [(x: 2..<4, y: 2..<4, (128, 128, 128, 255))])
        #expect(try #require(MarginTrimmer.Proof(clear)).printed == CGRect(x: 2, y: 2, width: 2, height: 2))
        let translucent = try PageFixture.bitmap(width: 6, height: 6, fill: (0, 0, 0, 0),
                                                 blocks: [(x: 1..<5, y: 1..<5, (255, 255, 255, 128))])
        #expect(try #require(MarginTrimmer.Proof(translucent)).printed == CGRect(x: 1, y: 1, width: 4, height: 4))
    }

    @Test("A page with nothing on it is all margin")
    func cropRectEmptyPage() throws {
        let image = try PageFixture.bitmap(width: 8, height: 4, fill: (255, 255, 255, 255), blocks: [])
        let rect = try #require(MarginTrimmer.Proof(image)).printed
        #expect(rect == nil)
    }

    @Test("Cropping a 100 point page removes white margins around grey content")
    func cropProcess() async throws {
        let image = PageFixture.image(size: CGSize(width: 100, height: 100), fill: .white,
                                      rects: [(CGRect(x: 20, y: 30, width: 40, height: 20), UIColor(white: 0.5, alpha: 1))])
        let output = try #require(await Task.detached { MarginTrimmer().process(image) }.value)
        #expect(output !== image)
        #expect(output.scale == 1)
        let cg = try #require(output.cgImage)
        #expect(cg.width == 40 && cg.height == 20, "Got \(cg.width) x \(cg.height)")
        let sample = try #require(PageFixture.pixel(cg, x: cg.width / 2, y: cg.height / 2))
        #expect(abs(Int(sample.0) - 128) <= 8, "The crop is centred on the grey content")
    }

    @Test("A blank page is not left unchanged: it is re-wrapped at scale 1 covering the whole image")
    func cropBlankPage() async throws {
        let image = PageFixture.image(size: CGSize(width: 50, height: 50), scale: 1, fill: .white)
        let output = try #require(await Task.detached { MarginTrimmer().process(image) }.value)
        #expect(output !== image)
        #expect(output.cgImage?.width == 50)
        #expect(output.cgImage?.height == 50)
        #expect(output.scale == 1)
    }

    @Test("A blank scale-2 page keeps all of its pixels")
    func cropBlankRetinaPage() async throws {
        let image = PageFixture.image(size: CGSize(width: 50, height: 50), scale: 2, fill: .white)
        let output = try #require(await Task.detached { MarginTrimmer().process(image) }.value)
        #expect(output.cgImage?.width == 100)
        #expect(output.cgImage?.height == 100)
        #expect(output.scale == 1, "The source scale is still dropped, so the whole 100 px page is 100 points")
    }

    @Test("Cropping drops the source scale and orientation")
    func cropDropsScaleAndOrientation() async throws {
        let base = PageFixture.image(size: CGSize(width: 100, height: 100), fill: .white,
                                     rects: [(CGRect(x: 20, y: 20, width: 60, height: 60), UIColor(white: 0.5, alpha: 1))])
        let rotated = UIImage(cgImage: try #require(base.cgImage), scale: 2, orientation: .left)
        let output = try #require(await Task.detached { MarginTrimmer().process(rotated) }.value)
        #expect(output.scale == 1)
        #expect(output.imageOrientation == .up)
    }

    @Test("For a scale-2 page the crop rectangle is measured in pixels and lands on the content")
    func cropRetinaOffset() async throws {
        let image = PageFixture.image(size: CGSize(width: 100, height: 100), scale: 2, fill: .white,
                                      rects: [(CGRect(x: 20, y: 30, width: 40, height: 20), UIColor(white: 0.5, alpha: 1))])
        let output = try #require(await Task.detached { MarginTrimmer().process(image) }.value)
        let cg = try #require(output.cgImage)
        #expect(cg.width == 80 && cg.height == 40, "Got \(cg.width) x \(cg.height)")
        let corner = try #require(PageFixture.pixel(cg, x: 1, y: 1))
        #expect(abs(Int(corner.0) - 128) <= 8, "The crop starts on the content, not in the white margin")
    }

    @Test("An image without a bitmap is returned unchanged")
    func cropWithoutBitmap() async {
        let image = UIImage(ciImage: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10)))
        let output = await Task.detached { MarginTrimmer().process(image) }.value
        #expect(output === image)
    }

    @Test("Crop identifiers are constant and non-empty")
    func cropIdentifier() {
        #expect(MarginTrimmer().identifier == MarginTrimmer().identifier)
        #expect(!MarginTrimmer().identifier.isEmpty)
    }
}

enum PageFixture {
    static func image(size: CGSize, scale: CGFloat = 1, fill: UIColor = UIColor(white: 0.5, alpha: 1),
                      rects: [(CGRect, UIColor)] = []) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            fill.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (rect, colour) in rects {
                colour.setFill()
                context.fill(rect)
            }
        }
    }

    typealias RGBA = (UInt8, UInt8, UInt8, UInt8)

    static func bitmap(width: Int, height: Int, fill: RGBA, blocks: [(x: Range<Int>, y: Range<Int>, RGBA)]) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        func put(_ x: Int, _ y: Int, _ colour: RGBA) {
            let alpha = Int(colour.3)
            let index = (y * width + x) * 4
            pixels[index] = UInt8(Int(colour.0) * alpha / 255)
            pixels[index + 1] = UInt8(Int(colour.1) * alpha / 255)
            pixels[index + 2] = UInt8(Int(colour.2) * alpha / 255)
            pixels[index + 3] = colour.3
        }
        for y in 0..<height { for x in 0..<width { put(x, y, fill) } }
        for block in blocks { for y in block.y { for x in block.x { put(x, y, block.2) } } }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        return try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    static func pixel(_ image: CGImage, x: Int, y: Int) -> RGBA? {
        var data = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = data.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
            return true
        }
        return drawn ? (data[0], data[1], data[2], data[3]) : nil
    }

    static func withOverrides(_ values: [String: Any], _ body: () async -> Void) async {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(saved.merging(values) { _, new in new }, forName: UserDefaults.argumentDomain)
        await body()
        defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain)
    }
}
