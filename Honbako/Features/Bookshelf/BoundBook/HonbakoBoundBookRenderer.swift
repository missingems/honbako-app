import CoreGraphics
import Metal
import simd

final class HonbakoBoundBookRenderer: @unchecked Sendable {
    private struct Frame { var projection: simd_float4x4; var eye, light: SIMD4<Float> }
    private struct Uniforms { var model: simd_float4x4; var size, cloth, pages: SIMD4<Float> }
    private struct Shadow { var rect, shape, color: SIMD4<Float> }

    static let shared: HonbakoBoundBookRenderer? = {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        return HonbakoBoundBookRenderer(device: device, library: library)
    }()

    #if targetEnvironment(simulator)
    private static let transient = MTLStorageMode.private
    #else
    private static let transient = MTLStorageMode.memoryless
    #endif
    private static let pixelFormat = MTLPixelFormat.bgra8Unorm, depthFormat = MTLPixelFormat.depth32Float, samples = 4
    private static let eyeHeight: Float = 1150

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let shadow, book: MTLRenderPipelineState
    private let writesDepth, ignoresDepth: MTLDepthStencilState

    init?(device: MTLDevice, library: MTLLibrary) {
        guard let queue = device.makeCommandQueue() else { return nil }
        func pipeline(_ vertex: String, _ fragment: String, blends: Bool) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex); d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = Self.pixelFormat; d.depthAttachmentPixelFormat = Self.depthFormat; d.rasterSampleCount = Self.samples
            if blends {
                let c = d.colorAttachments[0]!; c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        let depth = MTLDepthStencilDescriptor(); depth.depthCompareFunction = .lessEqual; depth.isDepthWriteEnabled = true
        let none = MTLDepthStencilDescriptor(); none.depthCompareFunction = .always; none.isDepthWriteEnabled = false
        guard let shadow = pipeline("boundShadowVertex", "boundShadowFragment", blends: true), let book = pipeline("boundVertex", "boundFragment", blends: false),
              let writes = device.makeDepthStencilState(descriptor: depth), let ignores = device.makeDepthStencilState(descriptor: none) else { return nil }
        self.device = device; self.queue = queue; self.shadow = shadow; self.book = book; writesDepth = writes; ignoresDepth = ignores
    }

    func picture(of shape: HonbakoBoundBook, cloth: SIMD3<Float>, size: CGSize, center: CGPoint, scale: CGFloat, dark: Bool) async -> CGImage? {
        let mesh = HonbakoBoundBookMesh(shape)
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        func target(_ format: MTLPixelFormat, samples: Int) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.textureType = samples > 1 ? .type2DMultisample : .type2D; d.sampleCount = samples
            d.usage = samples > 1 ? .renderTarget : [.renderTarget, .shaderRead]; d.storageMode = samples > 1 ? Self.transient : .shared
            return device.makeTexture(descriptor: d)
        }
        guard width > 0, height > 0, width < 8000, height < 8000,
              let vertices = device.makeBuffer(bytes: mesh.vertices, length: mesh.vertices.count * MemoryLayout<HonbakoBoundVertex>.stride),
              let indices = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * 2),
              let color = target(Self.pixelFormat, samples: Self.samples), let depth = target(Self.depthFormat, samples: Self.samples),
              let result = target(Self.pixelFormat, samples: 1), let commands = queue.makeCommandBuffer() else { return nil }

        let w = Float(size.width), h = Float(size.height), d = Self.eyeHeight, row = Float(center.y)
        let eye = SIMD3<Float>(0, row - 0.62 * min(w, h), d)
        var projection = simd_float4x4(0)
        projection.columns = ([2 / w, 0, 0, 0], [0, 2 / h, 0, 0], [-(eye.x / d) * 2 / w, -(eye.y / d) * 2 / h, -1 / d, -1 / d], [0, 0, 0.5, 1])
        let light = simd_normalize(SIMD3<Float>(-0.46, 0.60, 0.86)), night: Float = dark ? 1 : 0
        var frame = Frame(projection: projection, eye: SIMD4(eye, 0), light: SIMD4(light, night))

        let rise = shape.thickness, shrink = (d - rise) / d
        let x = Float(center.x) * shrink + eye.x * (1 - shrink), y = row * shrink + eye.y * (1 - shrink)
        var model = matrix_identity_float4x4
        model.columns.0.x = shrink; model.columns.1.y = shrink; model.columns.2.z = shrink
        model.columns.3 = [x - shape.artOffset * shrink, y, shape.thickness * shrink / 2, 1]
        var uniforms = Uniforms(model: model, size: [Float(shape.art.width), Float(shape.art.height), shape.thickness, shape.millimetre],
                                cloth: SIMD4(cloth, shape.binding == .hardback ? 1 : 0), pages: [Float(shape.pages), 0, 0, 0])
        let half = SIMD2<Float>(shape.width / 2, Float(shape.art.height) / 2) * shrink, away = SIMD2(-light.x, -light.y) / light.z
        let place = SIMD2(x - shape.artOffset * shrink, y)
        let cast = place + away * shape.thickness * 0.42
        let shadows = [Shadow(rect: [cast.x, cast.y, half.x, half.y], shape: [2.6 + shape.thickness * 0.14, 0, 0, 0], color: [0.10, 0.09, 0.13, dark ? 0.42 : 0.17]),
                       Shadow(rect: [place.x + 0.4, place.y - 0.8, half.x, half.y], shape: [1.4, 0, 0, 0], color: [0.10, 0.09, 0.13, dark ? 0.40 : 0.16])]

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color; pass.colorAttachments[0].resolveTexture = result
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth; pass.depthAttachment.loadAction = .clear; pass.depthAttachment.clearDepth = 1; pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
        encoder.setDepthStencilState(ignoresDepth); encoder.setRenderPipelineState(shadow)
        encoder.setVertexBytes(shadows, length: MemoryLayout<Shadow>.stride * shadows.count, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: shadows.count)
        encoder.setDepthStencilState(writesDepth); encoder.setRenderPipelineState(book)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 2)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 2)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indices.count, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0)
        encoder.endEncoding()
        await withCheckedContinuation { continuation in
            commands.addCompletedHandler { _ in continuation.resume() }
            commands.commit()
        }
        guard commands.status == .completed,
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let bytes = canvas.data else { return nil }
        result.getBytes(bytes, bytesPerRow: canvas.bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return canvas.makeImage()
    }
}
