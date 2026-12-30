import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import VideoToolbox

actor HonbakoPictureSharpener {
    static let shared = HonbakoPictureSharpener()

    static let leastScale: CGFloat = 1.15
    static let mostScale: CGFloat = 4

    static func scale(from width: Int, toShow shown: CGFloat) -> CGFloat? {
        guard width > 0, shown.isFinite else { return nil }
        let scale = min(shown / CGFloat(width), mostScale)
        return scale >= leastScale ? scale : nil
    }

    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func sharpened(_ picture: CGImage, by scale: CGFloat, rest: @Sendable () async -> Void = {}) async -> CGImage? {
        if isBusy { await withCheckedContinuation { waiting.append($0) } } else { isBusy = true }
        defer {
            if let next = waiting.popLast() { next.resume() } else { isBusy = false }
        }
        await rest()
        guard !Task.isCancelled else { return nil }
        if let fine = await fine(picture, by: scale, rest: rest) { return fine }
        guard !Task.isCancelled else { return nil }
        return Self.plain(picture, by: scale)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func plain(_ picture: CGImage, by scale: CGFloat) -> CGImage? {
        let scale = min(scale, mostScale)
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = CIImage(cgImage: picture)
        lanczos.scale = Float(scale)
        lanczos.aspectRatio = 1
        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = lanczos.outputImage
        sharpen.sharpness = 0.35
        sharpen.radius = Float(scale) * 0.8
        guard let output = sharpen.outputImage else { return nil }
        let extent = CGRect(x: 0, y: 0, width: (CGFloat(picture.width) * scale).rounded(.down),
                            height: (CGFloat(picture.height) * scale).rounded(.down))
        return context.createCGImage(output, from: extent, format: .RGBA8, colorSpace: space(for: picture))
    }

    private static func space(for picture: CGImage) -> CGColorSpace {
        CGColorSpace(name: picture.colorSpace?.isWideGamutRGB == true ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
    }

    struct Pieces {
        static let side = 512, overlap = 24
        static var step: Int { side - 2 * overlap }

        struct Piece: Equatable {
            let x: Int, y: Int
            let columns: Range<Int>, rows: Range<Int>
        }

        let width: Int, height: Int
        let all: [Piece]

        init(of picture: (width: Int, height: Int), scale: CGFloat) {
            func made(_ length: Int) -> Int { Int((CGFloat(length) * scale).rounded(.down)) }
            let (width, height) = (made(picture.width), made(picture.height))
            (self.width, self.height) = (width, height)
            func share(from start: Int, of length: Int, to end: Int) -> Range<Int> {
                made(start) ..< (start + Self.step >= length ? end : made(start + Self.step))
            }
            all = stride(from: 0, to: picture.height, by: Self.step).flatMap { y in
                stride(from: 0, to: picture.width, by: Self.step).map { x in
                    Piece(x: x, y: y, columns: share(from: x, of: picture.width, to: width),
                          rows: share(from: y, of: picture.height, to: height))
                }
            }
        }
    }

    private func fine(_ picture: CGImage, by scale: CGFloat, rest: @Sendable () async -> Void) async -> CGImage? {
        #if targetEnvironment(simulator)
        return nil
        #else
        guard #available(iOS 26.0, macOS 26.0, *), let setup = Self.setup(), setup.configurationModelStatus == .ready,
              let format = setup.__frameSupportedPixelFormats.first?.uint32Value else { return nil }
        let pieces = Pieces(of: (picture.width, picture.height), scale: scale)
        let space = Self.space(for: picture)
        guard let canvas = CGContext(data: nil, width: pieces.width, height: pieces.height, bitsPerComponent: 8,
                                     bytesPerRow: (pieces.width * 4 + 63) & ~63, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let memory = canvas.data,
              let small = Self.buffer(setup.sourcePixelBufferAttributes, side: Pieces.side, format: format),
              let large = Self.buffer(setup.destinationPixelBufferAttributes, side: Pieces.side * setup.scaleFactor, format: format),
              let from = VTFrameProcessorFrame(buffer: small, presentationTimeStamp: .zero),
              let to = VTFrameProcessorFrame(buffer: large, presentationTimeStamp: .zero),
              let task = VTSuperResolutionScalerParameters(sourceFrame: from, previousFrame: nil, previousOutputFrame: nil,
                                                           opticalFlow: nil, submissionMode: .random, destinationFrame: to)
        else { return nil }
        let processor = VTFrameProcessor()
        do { try processor.startSession(configuration: setup) } catch { return nil }
        defer { processor.endSession() }

        let whole = CIImage(cgImage: picture).clampedToExtent()
        let (side, overlap) = (CGFloat(Pieces.side), CGFloat(Pieces.overlap))
        let reduce = scale / CGFloat(setup.scaleFactor)
        for piece in pieces.all {
            await rest()
            guard !Task.isCancelled else { return nil }
            let bottom = CGFloat(picture.height - piece.y) - side + overlap
            Self.context.render(whole.transformed(by: .init(translationX: overlap - CGFloat(piece.x), y: -bottom)),
                                to: small, bounds: CGRect(x: 0, y: 0, width: side, height: side), colorSpace: space)
            guard (try? await processor.process(parameters: task)) != nil else { return nil }
            let top = CGFloat(piece.y) * scale - overlap * scale
            let placed = CIImage(cvPixelBuffer: large, options: [.colorSpace: space]).transformed(
                by: CGAffineTransform(translationX: (CGFloat(piece.x) - overlap) * scale, y: CGFloat(pieces.height) - top - side * scale)
                    .scaledBy(x: reduce, y: reduce), highQualityDownsample: true)
            Self.context.render(placed, toBitmap: memory + piece.rows.lowerBound * canvas.bytesPerRow + piece.columns.lowerBound * 4,
                                rowBytes: canvas.bytesPerRow,
                                bounds: CGRect(x: piece.columns.lowerBound, y: pieces.height - piece.rows.upperBound,
                                               width: piece.columns.count, height: piece.rows.count),
                                format: .RGBA8, colorSpace: space)
        }
        return canvas.makeImage()
        #endif
    }

    #if !targetEnvironment(simulator)
    @available(iOS 26.0, macOS 26.0, *)
    static func setup() -> VTSuperResolutionScalerConfiguration? {
        guard VTSuperResolutionScalerConfiguration.isSupported else { return nil }
        return .init(frameWidth: Pieces.side, frameHeight: Pieces.side, scaleFactor: 4, inputType: .image,
                     usePrecomputedFlow: false, qualityPrioritization: .normal,
                     revision: VTSuperResolutionScalerConfiguration.defaultRevision)
    }

    private static func buffer(_ attributes: [String: any Sendable], side: Int, format: OSType) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = attributes.merging([kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()]) { own, _ in own }
        CVPixelBufferCreate(nil, side, side, format, attributes as CFDictionary, &buffer)
        guard let buffer else { return nil }
        for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                             (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB),
                             (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
            CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
        }
        return buffer
    }
    #endif
}
