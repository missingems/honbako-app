import Foundation
@preconcurrency import Metal
import UIKit

final class HonbakoCoverMetalRenderer: @unchecked Sendable {
    static let shared = HonbakoCoverMetalRenderer()

    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    private let reportLock = NSLock()
    private var reported = false

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let function = device.makeDefaultLibrary()?.makeFunction(name: "honbako_cover_material"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    func render(_ image: UIImage) -> UIImage? {
        guard let original = image.cgImage, image.imageOrientation == .up,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = original.width, height = original.height
        let rowBytes = width * 4
        let size = MTLSize(width: width, height: height, depth: 1)
        guard let inputBuffer = device.makeBuffer(length: rowBytes * height, options: .storageModeShared),
              let outputBuffer = device.makeBuffer(length: rowBytes * height, options: .storageModeShared) else { return nil }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: inputBuffer.contents(), width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: rowBytes, space: colorSpace,
                                      bitmapInfo: bitmapInfo) else { return nil }
        context.draw(original, in: CGRect(x: 0, y: 0, width: width, height: height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
            width: width, height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = .shaderRead
        guard let input = device.makeTexture(descriptor: descriptor) else { return nil }
        descriptor.usage = .shaderWrite
        guard let output = device.makeTexture(descriptor: descriptor),
              let command = queue.makeCommandBuffer(), let upload = command.makeBlitCommandEncoder() else { return nil }
        upload.copy(from: inputBuffer, sourceOffset: 0, sourceBytesPerRow: rowBytes, sourceBytesPerImage: rowBytes * height,
                    sourceSize: size, to: input, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        upload.endEncoding()
        guard let encoder = command.makeComputeCommandEncoder() else { return nil }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        let threads = pipeline.threadExecutionWidth
        let group = MTLSize(width: threads, height: max(1, min(8, pipeline.maxTotalThreadsPerThreadgroup / threads)), depth: 1)
        encoder.dispatchThreads(size, threadsPerThreadgroup: group)
        encoder.endEncoding()
        guard let download = command.makeBlitCommandEncoder() else { return nil }
        download.copy(from: output, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: size,
                      to: outputBuffer, destinationOffset: 0, destinationBytesPerRow: rowBytes,
                      destinationBytesPerImage: rowBytes * height)
        download.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }

        let retained = Unmanaged.passRetained(outputBuffer as AnyObject).toOpaque()
        guard let provider = CGDataProvider(dataInfo: retained, data: outputBuffer.contents(), size: rowBytes * height,
                releaseData: { info, _, _ in info.map { Unmanaged<AnyObject>.fromOpaque($0).release() } }) else {
            Unmanaged<AnyObject>.fromOpaque(retained).release()
            return nil
        }
        guard let bitmap = CGImage(width: width, height: height,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes, space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider, decode: nil,
                shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        reportOnce(width: bitmap.width, height: bitmap.height)
        return UIImage(cgImage: bitmap, scale: image.scale, orientation: .up)
    }

    private func reportOnce(width: Int, height: Int) {
        guard HonbakoProStore.personalFeaturesEnabled else { return }
        reportLock.lock()
        defer { reportLock.unlock() }
        guard !reported else { return }
        let status: [String: Any] = ["renderer": "Metal", "material": "printed-cover-v1",
            "rendered": true, "pixelWidth": width, "pixelHeight": height,
            "updatedAt": Date.now.ISO8601Format()]
        guard let data = try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]) else { return }
        do {
            try data.write(to: URL.cachesDirectory.appending(path: "HonbakoCoverMaterialStatus.json"), options: .atomic)
            reported = true
        } catch { }
    }
}
