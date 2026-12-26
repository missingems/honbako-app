@testable import Honbako
import Foundation
import ImageIO
import Nuke
import Testing
import UIKit
import UniformTypeIdentifiers

@MainActor
@Suite(.serialized)
struct HonbakoPageBitmapTests {
    enum Picture: String, CaseIterable, Sendable {
        case jpeg, turnedJPEG, wideGamutJPEG, greyJPEG, clearPNG, deepPNG
    }

    @Test("A page leaves its request decoded, the same pixels as Nuke's own decoding, with its edge colours",
          arguments: Picture.allCases)
    func decodedOnce(picture: Picture) async throws {
        let data = try Self.data(of: picture)
        let (pipeline, close) = Self.pipeline()
        defer { close() }
        let expected = try await pipeline.image(for: ImageRequest(id: UUID().uuidString, data: { data }))
        let page = try await pipeline.image(for: ImageRequest(id: UUID().uuidString, data: { data }, processors: [Self.edges()]))
        let made = try #require(page.cgImage), reference = try #require(expected.cgImage)

        #expect(page.size == expected.size)
        #expect(page.scale == expected.scale)
        #expect(page.imageOrientation == expected.imageOrientation)
        #expect(made.colorSpace == reference.colorSpace)
        for space in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            #expect(try Self.pixels(made, in: space) == Self.pixels(reference, in: space), "Decoded otherwise, in \(space)")
        }

        #expect(made.bytesPerRow % 64 == 0, "Rows in line are shown without a copy")
        if picture == .greyJPEG {
            #expect(made.bitsPerPixel == 8, "A grey page keeps one byte a pixel")
        } else {
            #expect(made.bitsPerPixel == 32)
            #expect(made.bitmapInfo.contains(.byteOrder32Little))
            #expect(made.alphaInfo == (picture == .clearPNG ? .premultipliedFirst : .noneSkipFirst))
        }

        for crop in [HonbakoPreparedPageEdges.fullPage, CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)] {
            let colors = try #require(HonbakoPreparedPageEdges.cached(image: page, crop: crop), "Ready before the page is shown")
            #expect(colors == HonbakoPageEdgeColors.sample(image: reference, orientation: expected.imageOrientation, crop: crop))
        }
    }

    @Test("The margins of a page from its request are painted at once, with nothing left to sample")
    func edgesAreReadyWithThePage() async throws {
        let data = try Self.data(of: .jpeg)
        let (pipeline, close) = Self.pipeline()
        defer { close() }
        let page = try await pipeline.image(for: ImageRequest(id: UUID().uuidString, data: { data }, processors: [Self.edges()]))
        let background = HonbakoPageEdgeBackgroundView(frame: CGRect(x: 0, y: 0, width: 200, height: 400))
        background.update(image: page)
        #expect(background.isReady)
        #expect(background.colors == HonbakoPreparedPageEdges.cached(image: page))
        #expect(background.colors != nil)
    }

    @Test("A page another processor made anew is decoded too, not left for the screen to decode")
    func croppedPageIsDecoded() async throws {
        let data = try Self.data(of: .jpeg)
        let (pipeline, close) = Self.pipeline()
        defer { close() }
        let page = try await pipeline.image(for: ImageRequest(id: UUID().uuidString, data: { data },
                                                              processors: [MarginTrimmer(), Self.edges()]))
        let bitmap = try #require(page.cgImage)
        #expect(bitmap.bitmapInfo.contains(.byteOrder32Little))
        #expect(HonbakoPreparedPageEdges.cached(image: page) != nil)
    }

    @Test("A page made smaller on its way is drawn once: the last step takes it as it is, and reads its edge colours",
          arguments: [Picture.jpeg, .wideGamutJPEG, .greyJPEG, .clearPNG])
    func downsampledPageIsDrawnOnce(picture: Picture) async throws {
        let whole = try #require(UIImage(data: Self.data(of: picture)))
        let processor = DownsampleProcessor(width: 501, scaleFactor: 1)
        let smaller = try #require(await Task.detached { processor.process(whole) }.value)
        let page = try #require(Self.edges().process(smaller))
        #expect(page === smaller)
        let bitmap = try #require(page.cgImage)
        #expect(bitmap.bytesPerRow % 64 == 0, "Rows in line are shown without a copy")
        for crop in [HonbakoPreparedPageEdges.fullPage, CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)] {
            let colors = try #require(HonbakoPreparedPageEdges.cached(image: page, crop: crop), "Ready before the page is shown")
            #expect(colors == HonbakoPageEdgeColors.sample(image: bitmap, orientation: page.imageOrientation, crop: crop))
        }
        let fits = DownsampleProcessor(width: 5000, scaleFactor: 1)
        let untouched = try #require(await Task.detached { fits.process(whole) }.value)
        #expect(Self.edges().process(untouched) !== untouched)
    }

    @Test("An animated page is passed on as it came, still with its edge colours")
    func animatedPagesAreLeftAlone() throws {
        let still = try #require(UIImage(data: Self.data(of: .jpeg)))
        let request = ImageRequest(url: URL(string: "https://honbako.invalid/page.gif"))
        func processed(_ container: ImageContainer, isCompleted: Bool = true) throws -> ImageContainer {
            let context = ImageProcessingContext(request: request, response: ImageResponse(container: container, request: request),
                                                 isCompleted: isCompleted)
            return try Self.edges().process(container, context: context)
        }
        let gif = try processed(ImageContainer(image: still, type: .gif, data: Data([1, 2, 3])))
        #expect(gif.image === still)
        #expect(gif.data == Data([1, 2, 3]))
        #expect(HonbakoPreparedPageEdges.cached(image: gif.image) != nil)

        let frames = try #require(UIImage.animatedImage(with: [still, still], duration: 1))
        #expect(try processed(ImageContainer(image: frames)).image === frames)

        let preview = try #require(UIImage(data: Self.data(of: .jpeg)))
        #expect(try processed(ImageContainer(image: preview, isPreview: true), isCompleted: false).image === preview,
                "Part of a page is not worth decoding")
        #expect(HonbakoPreparedPageEdges.cached(image: preview) == nil)
    }

    private static func edges() -> HonbakoPageEdgePreparationProcessor {
        HonbakoPageEdgePreparationProcessor(request: URLRequest(url: URL(string: "https://honbako.invalid/\(UUID().uuidString)")!),
                                            sourceKey: nil, sourceVersion: nil, pageContext: nil, processors: [])
    }

    private static func pipeline() -> (ImagePipeline, () -> Void) {
        var configuration = ImagePipeline.Configuration()
        configuration.dataCache = nil
        configuration.imageCache = nil
        let pipeline = ImagePipeline(configuration: configuration)
        return (pipeline, { pipeline.invalidate() })
    }

    private static func pixels(_ image: CGImage, in name: CFString) throws -> [UInt8] {
        let space = try #require(CGColorSpace(name: name))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { memory in
            let context = try #require(CGContext(data: memory.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    private static func data(of picture: Picture) throws -> Data {
        let size = CGSize(width: 1115, height: 1601)
        let name = switch picture {
            case .wideGamutJPEG: CGColorSpace.displayP3
            case .greyJPEG: CGColorSpace.genericGrayGamma2_2
            default: CGColorSpace.sRGB
        }
        let space = try #require(CGColorSpace(name: name))
        let bits = picture == .deepPNG ? 16 : 8
        let info: UInt32 = switch picture {
            case .greyJPEG: CGImageAlphaInfo.none.rawValue
            case .clearPNG: CGImageAlphaInfo.premultipliedLast.rawValue
            case .deepPNG: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            default: CGImageAlphaInfo.noneSkipLast.rawValue
        }
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: bits,
                                             bytesPerRow: 0, space: space, bitmapInfo: info))
        func fill(_ rect: CGRect, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) throws {
            let parts = picture == .greyJPEG ? [(red + green + blue) / 3, 1] : [red, green, blue, picture == .clearPNG ? alpha : 1]
            context.setFillColor(try #require(CGColor(colorSpace: space, components: parts)))
            context.fill(rect)
        }
        try fill(CGRect(origin: .zero, size: size), 0.9, 0.85, 0.8, 0.5)
        for index in 0..<240 {
            try fill(CGRect(x: CGFloat(index * 137 % 1000) + 40, y: CGFloat(index * 211 % 1480) + 40, width: 47, height: 31),
                     CGFloat(index % 5) / 4, CGFloat(index % 7) / 6, CGFloat(index % 3) / 2, CGFloat(index % 4 + 1) / 4)
        }
        try fill(CGRect(x: 0, y: size.height - 9, width: size.width, height: 9), 0.8, 0.1, 0.1)
        try fill(CGRect(x: 0, y: 0, width: size.width / 2, height: 9), 0.1, 0.6, 0.2)
        try fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: 9), 0.1, 0.2, 0.7)
        try fill(CGRect(x: 0, y: 9, width: 9, height: size.height - 18), 0.05, 0.05, 0.05)
        try fill(CGRect(x: size.width - 9, y: 9, width: 9, height: size.height - 18), 0.95, 0.95, 0.3)
        let data = NSMutableData()
        let type: UTType = picture == .clearPNG || picture == .deepPNG ? .png : .jpeg
        let writer = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try #require(context.makeImage()), [
            kCGImageDestinationLossyCompressionQuality: 0.9, kCGImagePropertyOrientation: picture == .turnedJPEG ? 6 : 1
        ] as CFDictionary)
        try #require(CGImageDestinationFinalize(writer))
        return data as Data
    }
}
