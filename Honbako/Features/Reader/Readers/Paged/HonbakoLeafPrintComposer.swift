import AsyncDisplayKit
import QuartzCore
import UIKit

enum HonbakoLeafPrintComposer {
    struct Recipe: Equatable, @unchecked Sendable {
        let size: CGSize
        let scale: CGFloat
        let clip: CGPath
        fileprivate let asDisplayed: Bool
        let paper: UIColor?
        fileprivate let operations: [Operation]

        #if DEBUG
        var debugSteps: [String] { HonbakoLeafPrintComposer.describe(operations, depth: 0) }
        #endif
    }

    #if DEBUG
    fileprivate static func describe(_ operations: [Operation], depth: Int) -> [String] {
        let pad = String(repeating: "  ", count: depth)
        func at(_ rect: CGRect, _ t: CGAffineTransform) -> String {
            let r = rect.applying(t)
            return String(format: "(%.1f %.1f %.1f %.1f)", r.minX, r.minY, r.width, r.height)
        }
        return operations.flatMap { operation -> [String] in
            switch operation {
            case let .fill(color, rect, t):
                return [pad + "fill \(color.pattern != nil ? "pattern" : "\(color.components ?? [])") " + at(rect, t)]
            case let .tiles(image, _, rect, t):
                return [pad + "tiles \(image.width)x\(image.height) " + at(rect, t)]
            case let .image(image, rect, t):
                return [pad + "image \(image.width)x\(image.height) " + at(rect, t)]
            case let .gradient(_, rect, t):
                return [pad + "gradient " + at(rect, t)]
            case let .sheet(sheet, t):
                return [pad + "sheet \(sheet.sheet.index) " + at(CGRect(origin: .zero, size: sheet.size), t)]
            case let .shape(shape, t):
                return [pad + "shape " + at(shape.path.boundingBoxOfPath, t)]
            case let .group(clips, opacity, children):
                return [pad + "group clips \(clips.map { at($0.path.boundingBoxOfPath, $0.transform) }) opacity \(opacity)"]
                    + describe(children, depth: depth + 1)
            }
        }
    }
    #endif

    fileprivate struct Clip: Equatable {
        let path: CGPath
        let evenOdd: Bool
        let transform: CGAffineTransform
    }

    fileprivate struct Shape: Equatable {
        let path: CGPath
        let fill: CGColor?
        let evenOdd: Bool
        let stroke: CGColor?
        let lineWidth: CGFloat
        let lineCap: CGLineCap
        let lineJoin: CGLineJoin
        let miterLimit: CGFloat
    }

    fileprivate struct Gradient: Equatable {
        let colors: [CGColor]
        let locations: [CGFloat]?
        let start: CGPoint
        let end: CGPoint
    }

    fileprivate indirect enum Operation: Equatable {
        case fill(CGColor, CGRect, CGAffineTransform)
        case image(CGImage, CGRect, CGAffineTransform)
        case tiles(CGImage, CGSize, CGRect, CGAffineTransform)
        case gradient(Gradient, CGRect, CGAffineTransform)
        case shape(Shape, CGAffineTransform)
        case sheet(TextSheetDrawing, CGAffineTransform)
        case group(clips: [Clip], opacity: CGFloat,
                   children: [Operation])
    }

    @MainActor
    static func recipe(of view: UIView, clip: CGPath, scale: CGFloat,
                       paper: UIColor? = HonbakoPaperSurface.backgroundColor) -> Recipe? {
        let root = view.layer
        guard !root.isHidden, root.opacity > 0 else { return nil }
        guard let rootOperations = operations(of: root, isRoot: true) else { return nil }
        return Recipe(size: view.bounds.size, scale: scale, clip: clip, asDisplayed: scale >= view.traitCollection.displayScale,
                      paper: paper, operations: rootOperations)
    }

    @MainActor
    static func snapshot(of view: UIView, clip: CGPath? = nil, scale: CGFloat? = nil) -> UIImage {
        view.layoutIfNeeded()
        let scale = scale ?? max(1, view.traitCollection.displayScale)
        let clip = clip ?? CGPath(rect: view.bounds, transform: nil)
        return HonbakoInlineJapaneseOverlayView.withSnapshotsSuppressed(in: view) {
            if let recipe = recipe(of: view, clip: clip, scale: scale) { return render(recipe) }
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = false
            return UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
                context.cgContext.addPath(clip)
                context.cgContext.clip()
                HonbakoPaperSurface.backgroundColor.setFill()
                context.fill(view.bounds)
                view.layer.render(in: context.cgContext)
            }
        }
    }

    #if DEBUG
    @MainActor static var debugDeclined: String?
    #endif

    @MainActor
    private static func declined(_ reason: @autoclosure () -> String, _ layer: CALayer) -> [Operation]? {
        #if DEBUG
        debugDeclined = "\(reason()) at \(type(of: layer)) of \(layer.delegate.map { "\(type(of: $0))" } ?? "no view")"
        #endif
        return nil
    }

    private static let plainDraw = class_getMethodImplementation(UIView.self, #selector(UIView.draw(_:)))
    private static let plainImageDraw = class_getMethodImplementation(UIImageView.self, #selector(UIView.draw(_:)))
    private static let plainLayerDraw = class_getMethodImplementation(CALayer.self, #selector(CALayer.draw(in:)))
    private static let plainLayerDisplay = class_getMethodImplementation(CALayer.self, #selector(CALayer.display))

    @MainActor
    private static func drawsItself(_ layer: CALayer) -> Bool {
        if let layer = layer as? _ASDisplayLayer {
            guard let node = layer.asyncdisplaykit_node else { return true }
            return type(of: node) != ASDisplayNode.self
        }
        if layer.needsDisplay() { return true }
        let kind: AnyClass = type(of: layer)
        if kind != CALayer.self, !(layer is CAGradientLayer), !(layer is CAShapeLayer),
           class_getMethodImplementation(kind, #selector(CALayer.draw(in:))) != plainLayerDraw
            || class_getMethodImplementation(kind, #selector(CALayer.display)) != plainLayerDisplay { return true }
        if let view = layer.delegate as? UIView {
            let plain = view is UIImageView ? plainImageDraw : plainDraw
            if class_getMethodImplementation(type(of: view), #selector(UIView.draw(_:))) != plain { return true }
        }
        return false
    }

    @MainActor
    private static func stock(of layer: CALayer) -> (image: CGImage, size: CGSize)? {
        guard let colour = (layer.delegate as? UIView)?.backgroundColor else { return nil }
        for (pattern, tile) in [(HonbakoPaperSurface.backgroundColor, HonbakoPaperSurface.backgroundTile),
                                (HonbakoPaperSurface.inkColor, HonbakoPaperSurface.inkTile)]
        where colour === pattern || colour.isEqual(pattern) {
            guard let image = tile.cgImage else { return nil }
            return (image, tile.size)
        }
        return nil
    }

    @MainActor
    private static func skipped(_ layer: CALayer) -> Bool {
        if layer.delegate is HonbakoInlineJapaneseOverlayView { return true }
        guard let page = (layer.superlayer?.delegate as? ZoomableScrollView)?.zoomView else { return false }
        return layer !== page.layer
    }

    @MainActor
    private static func operations(of layer: CALayer, isRoot: Bool) -> [Operation]? {
        let toParent: CGAffineTransform
        if isRoot {
            toParent = CGAffineTransform(translationX: -layer.bounds.minX, y: -layer.bounds.minY)
        } else {
            guard let placed = placement(of: layer) else { return nil }
            toParent = placed
        }
        return contents(of: layer, transform: toParent, isRoot: isRoot)
    }

    @MainActor
    private static func placement(of layer: CALayer) -> CGAffineTransform? {
        guard CATransform3DIsAffine(layer.transform) else { return nil }
        let size = layer.bounds.size
        let anchor = CGPoint(x: layer.anchorPoint.x * size.width, y: layer.anchorPoint.y * size.height)
        var transform = CGAffineTransform(translationX: layer.position.x, y: layer.position.y)
        transform = CATransform3DGetAffineTransform(layer.transform).concatenating(transform)
        transform = CGAffineTransform(translationX: -anchor.x - layer.bounds.minX, y: -anchor.y - layer.bounds.minY)
            .concatenating(transform)
        return transform
    }

    @MainActor
    private static func contents(of layer: CALayer, transform: CGAffineTransform, isRoot: Bool) -> [Operation]? {
        if let page = layer.delegate as? TextSheetView { return [.sheet(page.drawing, transform)] }
        if drawsItself(layer) {
            #if DEBUG
            debugDeclined = "\(type(of: layer)) of \(layer.delegate.map { "\(type(of: $0))" } ?? "no view")"
            #endif
            return nil
        }
        guard !layer.isGeometryFlipped, layer.filters?.isEmpty ?? true, layer.backgroundFilters?.isEmpty ?? true,
              layer.compositingFilter == nil, layer.shadowOpacity == 0 || layer.shadowColor == nil,
              layer.borderWidth == 0 || layer.borderColor == nil else { return declined("flags", layer) }
        let bounds = layer.bounds
        var drawn: [Operation] = []
        if let color = layer.backgroundColor, color.alpha > 0 {
            guard layer.cornerRadius == 0 || layer.masksToBounds else { return declined("corner", layer) }
            if color.pattern != nil {
                guard let stock = stock(of: layer) else { return declined("stock", layer) }
                drawn.append(.tiles(stock.image, stock.size, bounds, transform))
            } else {
                drawn.append(.fill(color, bounds, transform))
            }
        }
        if let gradient = layer as? CAGradientLayer {
            guard gradient.type == .axial, let colors = gradient.colors as? [CGColor], !colors.isEmpty else { return declined("gradient", layer) }
            drawn.append(.gradient(Gradient(colors: colors, locations: gradient.locations?.map { CGFloat($0.doubleValue) },
                                            start: gradient.startPoint, end: gradient.endPoint), bounds, transform))
        } else if let shape = layer as? CAShapeLayer {
            guard shape.lineDashPattern == nil, shape.strokeStart == 0, shape.strokeEnd == 1 else {
                return declined("dashed shape", layer)
            }
            if let path = shape.path {
                let fill = shape.fillColor.flatMap { $0.alpha > 0 ? $0 : nil }
                let stroke = shape.lineWidth > 0 ? shape.strokeColor.flatMap { $0.alpha > 0 ? $0 : nil } : nil
                guard fill?.pattern == nil, stroke?.pattern == nil else { return declined("pattern shape", layer) }
                if fill != nil || stroke != nil {
                    let cap: CGLineCap = shape.lineCap == .round ? .round : shape.lineCap == .square ? .square : .butt
                    let join: CGLineJoin = shape.lineJoin == .round ? .round : shape.lineJoin == .bevel ? .bevel : .miter
                    drawn.append(.shape(Shape(path: path, fill: fill, evenOdd: shape.fillRule == .evenOdd, stroke: stroke,
                                              lineWidth: shape.lineWidth, lineCap: cap, lineJoin: join,
                                              miterLimit: shape.miterLimit), transform))
                }
            }
        } else if layer is CATextLayer || layer is CAReplicatorLayer || layer is CATransformLayer
                    || layer is CAEmitterLayer || layer is CAScrollLayer && !(layer.sublayers ?? []).isEmpty {
            if !(layer is CAScrollLayer) { return declined("shape/text", layer) }
        }
        if let contents = layer.contents {
            guard CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return declined("contents", layer) }
            if let imageView = layer.delegate as? UIImageView, let shown = imageView.image,
               shown.imageOrientation != .up || shown.renderingMode == .alwaysTemplate { return declined("orientation", layer) }
            let image = contents as! CGImage
            guard layer.contentsCenter == CGRect(x: 0, y: 0, width: 1, height: 1),
                  let placed = place(image, in: layer) else { return declined("gravity", layer) }
            drawn.append(.image(placed.image, placed.rect, transform))
        }
        let children = (layer.sublayers ?? []).enumerated()
            .sorted { $0.element.zPosition == $1.element.zPosition ? $0.offset < $1.offset : $0.element.zPosition < $1.element.zPosition }
            .map(\.element)
        for child in children where !child.isHidden && child.opacity > 0 && !skipped(child) {
            guard let placed = placement(of: child) else { return declined("3D transform", child) }
            guard let inner = contents(of: child, transform: placed.concatenating(transform), isRoot: false) else { return nil }
            drawn.append(contentsOf: inner)
        }
        var clips: [Clip] = []
        if layer.masksToBounds, !isRoot {
            clips.append(Clip(path: CGPath(roundedRect: bounds, cornerWidth: layer.cornerRadius, cornerHeight: layer.cornerRadius,
                                           transform: nil), evenOdd: false, transform: transform))
        }
        if let mask = layer.mask, !(isRoot && mask is CAShapeLayer) {
            guard let shape = mask as? CAShapeLayer, let path = shape.path, shape.opacity == 1, !shape.isHidden,
                  shape.fillColor?.alpha == 1, shape.fillColor?.pattern == nil,
                  shape.strokeColor == nil || shape.lineWidth == 0, shape.contents == nil,
                  (shape.sublayers ?? []).isEmpty, let placed = placement(of: shape) else { return declined("mask", layer) }
            clips.append(Clip(path: path, evenOdd: shape.fillRule == .evenOdd, transform: placed.concatenating(transform)))
        }
        let opacity = isRoot ? 1 : CGFloat(layer.opacity)
        guard !clips.isEmpty || opacity < 1 else { return drawn }
        guard !drawn.isEmpty else { return [] }
        return [.group(clips: clips, opacity: opacity, children: drawn)]
    }

    @MainActor
    private static func place(_ image: CGImage, in layer: CALayer) -> (image: CGImage, rect: CGRect)? {
        var image = image
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        if layer.contentsRect != unit {
            let crop = layer.contentsRect
            let source = CGRect(x: crop.minX * CGFloat(image.width), y: crop.minY * CGFloat(image.height),
                                width: crop.width * CGFloat(image.width), height: crop.height * CGFloat(image.height))
            guard crop.minX >= 0, crop.minY >= 0, crop.maxX <= 1, crop.maxY <= 1,
                  let part = image.cropping(to: source.integral) else { return nil }
            image = part
        }
        let bounds = layer.bounds
        let scale = max(layer.contentsScale, 0.01)
        let natural = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        guard natural.width > 0, natural.height > 0 else { return nil }
        let rect: CGRect
        switch layer.contentsGravity {
        case .resize:
            rect = bounds
        case .resizeAspect, .resizeAspectFill:
            let ratio = layer.contentsGravity == .resizeAspect
                ? min(bounds.width / natural.width, bounds.height / natural.height)
                : max(bounds.width / natural.width, bounds.height / natural.height)
            let size = CGSize(width: natural.width * ratio, height: natural.height * ratio)
            rect = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        case .center:
            rect = CGRect(x: bounds.midX - natural.width / 2, y: bounds.midY - natural.height / 2,
                          width: natural.width, height: natural.height)
        default:
            return nil
        }
        return (image, rect)
    }

    nonisolated static func render(_ recipe: Recipe) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = recipe.scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: recipe.size, format: format).image { context in
            let cg = context.cgContext
            cg.addPath(recipe.clip)
            cg.clip()
            if let paper = recipe.paper {
                paper.setFill()
                context.fill(CGRect(origin: .zero, size: recipe.size))
            }
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(recipe.operations, in: cg, of: recipe)
            cg.endTransparencyLayer()
        }
    }

    nonisolated static func renderForScreen(_ recipe: Recipe, on paper: UIColor) -> UIImage? {
        let pixels = CGSize(width: (recipe.size.width * recipe.scale).rounded(), height: (recipe.size.height * recipe.scale).rounded())
        return HonbakoScreenPrint.image(width: Int(pixels.width), height: Int(pixels.height)) { context in
            context.translateBy(x: 0, y: pixels.height)
            context.scaleBy(x: recipe.scale, y: -recipe.scale)
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            paper.setFill()
            context.fill(CGRect(origin: .zero, size: recipe.size))
            context.addPath(recipe.clip)
            context.clip()
            draw(recipe.operations, in: context, of: recipe)
        }.map { UIImage(cgImage: $0, scale: recipe.scale, orientation: .up) }
    }

    private nonisolated static func drawSampled(_ image: CGImage, _ rect: CGRect, _ transform: CGAffineTransform, in context: CGContext,
                                                of recipe: Recipe) -> Bool {
        guard recipe.asDisplayed, transform.b == 0, transform.c == 0, transform.a > 0, transform.d > 0 else { return false }
        let scale = recipe.scale, placed = rect.applying(transform)
        let canvas = CGRect(x: 0, y: 0, width: (recipe.size.width * scale).rounded(), height: (recipe.size.height * scale).rounded())
        guard let made = HonbakoScreenPrint.sampled(image, over: placed.applying(CGAffineTransform(scaleX: scale, y: scale)), within: canvas)
        else { return false }
        context.interpolationQuality = .none
        context.translateBy(x: made.frame.minX / scale, y: made.frame.maxY / scale)
        context.scaleBy(x: 1, y: -1)
        context.draw(made.image, in: CGRect(x: 0, y: 0, width: made.frame.width / scale, height: made.frame.height / scale))
        return true
    }

    private nonisolated static func draw(_ operations: [Operation], in context: CGContext, of recipe: Recipe) {
        for operation in operations {
            context.saveGState()
            switch operation {
            case let .fill(color, rect, transform):
                context.concatenate(transform)
                context.setFillColor(color)
                context.fill(rect)
            case let .tiles(image, tile, rect, transform):
                context.concatenate(transform)
                context.clip(to: rect)
                let anchor = rect.origin
                let firstX = anchor.x + ((rect.minX - anchor.x) / tile.width).rounded(.down) * tile.width
                let firstY = anchor.y + ((rect.minY - anchor.y) / tile.height).rounded(.down) * tile.height
                var y = firstY
                while y < rect.maxY {
                    var x = firstX
                    while x < rect.maxX {
                        context.saveGState()
                        context.translateBy(x: x, y: y + tile.height)
                        context.scaleBy(x: 1, y: -1)
                        context.draw(image, in: CGRect(origin: .zero, size: tile))
                        context.restoreGState()
                        x += tile.width
                    }
                    y += tile.height
                }
            case let .image(image, rect, transform):
                if drawSampled(image, rect, transform, in: context, of: recipe) { break }
                context.concatenate(transform)
                context.translateBy(x: rect.minX, y: rect.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            case let .gradient(gradient, rect, transform):
                context.concatenate(transform)
                context.clip(to: rect)
                let space = CGColorSpaceCreateDeviceRGB()
                let colors = gradient.colors.map { $0.converted(to: space, intent: .defaultIntent, options: nil) ?? $0 }
                if let made = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: gradient.locations) {
                    let start = CGPoint(x: rect.minX + gradient.start.x * rect.width, y: rect.minY + gradient.start.y * rect.height)
                    let end = CGPoint(x: rect.minX + gradient.end.x * rect.width, y: rect.minY + gradient.end.y * rect.height)
                    context.drawLinearGradient(made, start: start, end: end,
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
            case let .sheet(sheet, transform):
                context.concatenate(transform)
                UIGraphicsPushContext(context)
                sheet.draw()
                UIGraphicsPopContext()
            case let .shape(shape, transform):
                context.concatenate(transform)
                if let fill = shape.fill {
                    context.addPath(shape.path)
                    context.setFillColor(fill)
                    context.fillPath(using: shape.evenOdd ? .evenOdd : .winding)
                }
                if let stroke = shape.stroke {
                    context.addPath(shape.path)
                    context.setStrokeColor(stroke)
                    context.setLineWidth(shape.lineWidth)
                    context.setLineCap(shape.lineCap)
                    context.setLineJoin(shape.lineJoin)
                    context.setMiterLimit(shape.miterLimit)
                    context.strokePath()
                }
            case let .group(clips, opacity, children):
                for clip in clips {
                    context.concatenate(clip.transform)
                    context.addPath(clip.path)
                    context.clip(using: clip.evenOdd ? .evenOdd : .winding)
                    context.concatenate(clip.transform.inverted())
                }
                if opacity < 1 {
                    context.setAlpha(opacity)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    draw(children, in: context, of: recipe)
                    context.endTransparencyLayer()
                } else {
                    draw(children, in: context, of: recipe)
                }
            }
            context.restoreGState()
        }
    }
}

@MainActor
final class HonbakoPrintJob<Print> {
    private final class Box: @unchecked Sendable { var print: Print? }
    private let box = Box()
    private var drawing: DispatchWorkItem?

    init(_ draw: @escaping @Sendable () -> Print) {
        let box = box
        let drawing = DispatchWorkItem(qos: .userInitiated) { box.print = draw() }
        self.drawing = drawing
        DispatchQueue.global(qos: .userInitiated).async(execute: drawing)
    }

    deinit { drawing?.cancel() }

    var finished: Print {
        drawing?.wait()
        drawing = nil
        return box.print!
    }
}
