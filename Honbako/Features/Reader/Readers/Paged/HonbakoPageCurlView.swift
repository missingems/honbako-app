import UIKit

final class HonbakoPageCurlView: UIView {
    struct Artwork {
        fileprivate let front: UIImage
        fileprivate let back: UIImage
        fileprivate let mirrorsFront: Bool
        fileprivate let mirrorsBack: Bool
        fileprivate let stationary: UIImage?
        fileprivate let revealed: UIImage
        fileprivate let paired: Bool
        fileprivate let rightToLeft: Bool
        fileprivate var metal: HonbakoPageCurlMetalRenderer.Artwork?

        var needsPaperTextures: Bool { paired && metal == nil }

        var paperTextureSources: (front: CGImage, back: CGImage, mirrorsFront: Bool, mirrorsBack: Bool)? {
            guard let front = front.cgImage, let back = back.cgImage else { return nil }
            return (front, back, mirrorsFront, mirrorsBack)
        }

        var paperFacePrints: (front: UIImage, back: UIImage, mirrorsFront: Bool, mirrorsBack: Bool) {
            (front, back, mirrorsFront, mirrorsBack)
        }

        func withPaperTextures(_ textures: HonbakoPageCurlMetalRenderer.Artwork) -> Artwork {
            var artwork = self
            artwork.metal = textures
            return artwork
        }
    }

    private struct Strip {
        let front: CALayer
        let back: CALayer
        let shade: CALayer
        let lower: CGFloat
        let upper: CGFloat
        let top: CGFloat
        let bottom: CGFloat
    }

    private var strips: [Strip] = []
    private var metalRenderer: HonbakoPageCurlMetalRenderer?
    private let handoffPaper = CALayer()
    private let paper = CALayer()
    private let stationary = CALayer()
    private let revealed = CALayer()
    private let castShadow = CALayer()
    private let contactShadow = CALayer()
    private var shadowOutline: [CGPoint] = []
    private let paired: Bool
    let rightToLeft: Bool
    private var returnsPreviousLeaf: Bool { !paired && !rightToLeft }
    var laysPageDown: Bool { returnsPreviousLeaf }
    private let leafWidth: CGFloat
    private let hinge: CGFloat
    private var deformation: HonbakoPageCurlDeformation
    private var shape = HonbakoPageCurlDeformation.Shape(kind: .flat)
    private var dynamics: HonbakoPageCurlDynamics?
    private var dragOffset = CGPoint.zero
    private var lastDrag = CGPoint.zero
    private var projectedOutline: [CGPoint] = []
    private var spine: ReaderBookSpineView?
    private let sign: CGFloat

    convenience init(frame: CGRect, oldImages: [UIImage], newImages: [UIImage], rightToLeft: Bool) {
        self.init(frame: frame, artwork: Self.prepareArtwork(oldImages: oldImages, newImages: newImages, rightToLeft: rightToLeft))
    }

    init(frame: CGRect, artwork: Artwork) {
        paired = artwork.paired
        rightToLeft = artwork.rightToLeft
        leafWidth = paired ? frame.width / 2 : frame.width
        hinge = paired ? frame.width / 2 : 0
        sign = paired && !rightToLeft ? -1 : 1
        deformation = HonbakoPageCurlDeformation(size: CGSize(width: leafWidth, height: frame.height),
            grip: CGPoint(x: leafWidth * 0.85, y: frame.height * 0.75))
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = HonbakoPaperSurface.backgroundColor
        clipsToBounds = true
        if paired {
            let spine = ReaderBookSpineView()
            self.spine = spine
            addSubview(spine)
            spine.update(pageFrames: [CGRect(x: 0, y: 0, width: leafWidth, height: bounds.height),
                                      CGRect(x: leafWidth, y: 0, width: leafWidth, height: bounds.height)], enabled: true)
            spine.layoutIfNeeded()
        }
        stationary.name = "honbako.reader.stationary-paper"
        revealed.name = "honbako.reader.revealed-paper"
        layer.addSublayer(stationary)
        layer.addSublayer(revealed)
        for shadow in [castShadow, contactShadow] {
            shadow.frame = bounds
            shadow.shadowColor = UIColor.black.cgColor
            shadow.shadowOffset = .zero
            let receivingPaper = CAShapeLayer()
            receivingPaper.frame = bounds
            receivingPaper.path = ReaderBookSpineView.receivingPaperPath(in: bounds, paired: paired)
            shadow.mask = receivingPaper
            layer.addSublayer(shadow)
        }
        castShadow.name = "honbako.reader.cast-shadow"
        contactShadow.name = "honbako.reader.binding-contact-shadow"
        paper.name = "honbako.reader.moving-paper"
        layer.addSublayer(paper)
        shadowOutline = Self.outline(in: CGRect(x: 0, y: 0, width: leafWidth, height: bounds.height),
                                     bindingEdge: paired ? .left : .none)

        if paired, let prints = artwork.metal,
           let renderer = HonbakoPageCurlMetalRenderer(frame: bounds, artwork: prints, sign: sign) {
            metalRenderer = renderer
            addSubview(renderer)
        }
        if metalRenderer == nil { makeNativeStrips(artwork) }
        handoffPaper.name = "honbako.reader.initial-paper-handoff"
        handoffPaper.contentsGravity = .resize
        handoffPaper.isHidden = metalRenderer == nil
        layer.addSublayer(handoffPaper)
        metalRenderer?.didRenderFirstFrame = { [weak self] in
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self?.handoffPaper.isHidden = true
            CATransaction.commit()
        }
        prepareHandoff(artwork)
        updateReceivingArtwork(artwork)
        update(progress: 0)
    }

    private func makeNativeStrips(_ artwork: Artwork) {
        let orientedFront = Self.oriented(artwork.front, mirrored: artwork.mirrorsFront)
        let orientedBack = Self.oriented(artwork.back, mirrored: artwork.mirrorsBack)
        let count = 56
        let rows = 1
        for row in 0..<rows {
            let top = CGFloat(row) / CGFloat(rows)
            let bottom = CGFloat(row + 1) / CGFloat(rows)
            for index in 0..<count {
                let lower = CGFloat(index) / CGFloat(count)
                let upper = CGFloat(index + 1) / CGFloat(count)
                let front = makeFace(image: orientedFront, lower: lower, upper: upper, top: top, bottom: bottom)
                let back = makeFace(image: orientedBack, lower: lower, upper: upper, top: top, bottom: bottom)
                let shade = CALayer()
                shade.anchorPoint = .zero
                shade.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
                shade.backgroundColor = UIColor.black.cgColor
                shade.mask = makeFace(image: orientedFront, lower: lower, upper: upper, top: top, bottom: bottom)
                paper.addSublayer(front)
                paper.addSublayer(back)
                paper.addSublayer(shade)
                strips.append(Strip(front: front, back: back, shade: shade, lower: lower, upper: upper, top: top, bottom: bottom))
            }
        }
    }

    private func prepareHandoff(_ artwork: Artwork) {
        guard metalRenderer != nil else { handoffPaper.isHidden = true; return }
        handoffPaper.contents = artwork.front.cgImage
        handoffPaper.bounds = CGRect(x: 0, y: 0, width: leafWidth, height: bounds.height)
        handoffPaper.position = CGPoint(x: hinge + sign * leafWidth / 2, y: bounds.midY)
        handoffPaper.transform = CATransform3DMakeScale(sign * (artwork.mirrorsFront ? -1 : 1), 1, 1)
        handoffPaper.isHidden = false
    }

    static func prepareArtwork(oldImages: [UIImage], newImages: [UIImage], rightToLeft: Bool) -> Artwork {
        let faces = prepareFaces(oldImages: oldImages, newImages: newImages, rightToLeft: rightToLeft)
        guard faces.needsPaperTextures, let sources = faces.paperTextureSources,
              let textures = HonbakoPageCurlMetalRenderer.prepareArtwork(front: sources.front, back: sources.back,
                  mirrorsFront: sources.mirrorsFront, mirrorsBack: sources.mirrorsBack) else { return faces }
        return faces.withPaperTextures(textures)
    }

    static func prepareFaces(oldImages: [UIImage], newImages: [UIImage], rightToLeft: Bool) -> Artwork {
        let paired = oldImages.count == 2 && newImages.count == 2
        let returning = !paired && !rightToLeft
        let active = returning ? newImages[0] : oldImages[paired ? (rightToLeft ? 1 : 0) : 0]
        let back: UIImage
        let stationary: UIImage?
        let revealed: UIImage
        let mirrorsFront: Bool
        let mirrorsBack: Bool
        if paired {
            back = newImages[rightToLeft ? 0 : 1]
            stationary = oldImages[rightToLeft ? 0 : 1]
            revealed = newImages[rightToLeft ? 1 : 0]
            mirrorsFront = !rightToLeft
            mirrorsBack = rightToLeft
        } else {
            back = reversePaper(active)
            stationary = nil
            revealed = returning ? oldImages[0] : newImages[0]
            mirrorsFront = false
            mirrorsBack = false
        }
        return Artwork(front: active, back: back, mirrorsFront: mirrorsFront, mirrorsBack: mirrorsBack,
                       stationary: stationary, revealed: revealed, paired: paired, rightToLeft: rightToLeft, metal: nil)
    }

    @discardableResult
    func replaceArtwork(_ artwork: Artwork) -> Bool {
        guard artwork.paired == paired, artwork.rightToLeft == rightToLeft else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if metalRenderer != nil, artwork.metal == nil {
            metalRenderer?.delegate = nil
            metalRenderer?.removeFromSuperview()
            metalRenderer = nil
            makeNativeStrips(artwork)
        }
        updateReceivingArtwork(artwork)
        if let prints = artwork.metal { metalRenderer?.replaceArtwork(prints) }
        prepareHandoff(artwork)
        if !strips.isEmpty {
            let front = Self.oriented(artwork.front, mirrored: artwork.mirrorsFront).cgImage
            let back = Self.oriented(artwork.back, mirrored: artwork.mirrorsBack).cgImage
            for strip in strips {
                strip.front.contents = front
                strip.back.contents = back
                strip.shade.mask?.contents = front
            }
        }
        update(progress: 0)
        CATransaction.commit()
        return true
    }

    func refreshIncoming(_ artwork: Artwork) {
        guard artwork.paired == paired, artwork.rightToLeft == rightToLeft else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        revealed.contents = artwork.revealed.cgImage
        if let prints = artwork.metal { metalRenderer?.replaceArtwork(prints) }
        if !strips.isEmpty {
            let front = Self.oriented(artwork.front, mirrored: artwork.mirrorsFront).cgImage
            let back = Self.oriented(artwork.back, mirrored: artwork.mirrorsBack).cgImage
            for strip in strips {
                strip.front.contents = front
                strip.back.contents = back
                strip.shade.mask?.contents = front
            }
        }
        CATransaction.commit()
    }

    var isPaired: Bool { paired }
    private(set) var restingStationary: CGImage?

    func showStationary(_ contents: CGImage?, hidden: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stationary.contents = contents ?? restingStationary
        stationary.isHidden = hidden
        CATransaction.commit()
    }

    private func updateReceivingArtwork(_ artwork: Artwork) {
        restingStationary = artwork.stationary?.cgImage
        stationary.contents = restingStationary
        revealed.contents = artwork.revealed.cgImage
        stationary.contentsGravity = .resize
        revealed.contentsGravity = .resize
        if paired {
            stationary.frame = CGRect(x: rightToLeft ? 0 : leafWidth, y: 0, width: leafWidth, height: bounds.height)
            revealed.frame = CGRect(x: rightToLeft ? leafWidth : 0, y: 0, width: leafWidth, height: bounds.height)
        } else {
            stationary.frame = .zero
            revealed.frame = bounds
        }
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    private func makeFace(image: UIImage, lower: CGFloat, upper: CGFloat, top: CGFloat, bottom: CGFloat) -> CALayer {
        let face = CALayer()
        face.anchorPoint = .zero
        face.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        face.contents = image.cgImage
        face.contentsRect = CGRect(x: lower, y: top, width: upper - lower, height: bottom - top)
        face.contentsGravity = .resize
        face.minificationFilter = .linear
        face.magnificationFilter = .linear
        face.allowsEdgeAntialiasing = true
        face.edgeAntialiasingMask = [.layerTopEdge, .layerBottomEdge]
        return face
    }

    private(set) var lastProgress: CGFloat = 0

    func update(progress: CGFloat) {
        let travel = min(1, max(0, progress))
        lastProgress = travel
        let p = returnsPreviousLeaf ? 1 - travel : travel
        shape = deformation.shape(progress: p)
        func projected(_ point: HonbakoPageCurlDeformation.Vertex) -> CGPoint {
            HonbakoPageCurlGeometry.projected(point.paper, y: point.y, bounds: bounds, hinge: hinge, sign: sign)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalRenderer?.update(progress: p, deformation: deformation)
        for strip in strips {
            let a = vertex(at: strip.lower, y: strip.top * bounds.height, progress: p)
            let b = vertex(at: strip.upper, y: strip.top * bounds.height, progress: p)
            let c = vertex(at: strip.upper, y: strip.bottom * bounds.height, progress: p)
            let d = vertex(at: strip.lower, y: strip.bottom * bounds.height, progress: p)
            let topA = projected(a), topB = projected(b)
            let bottomA = projected(d), bottomB = projected(c)
            let transform = HonbakoPageCurlGeometry.transform(topLeft: topA, topRight: topB,
                                                         bottomRight: bottomB, bottomLeft: bottomA)
            let frontFacing = cos((a.paper.angle + b.paper.angle + c.paper.angle + d.paper.angle) / 4) >= 0
            strip.front.transform = transform
            strip.back.transform = transform
            strip.shade.transform = transform
            strip.front.isHidden = !frontFacing
            strip.back.isHidden = frontFacing
            strip.shade.mask?.contents = frontFacing ? strip.front.contents : strip.back.contents
            strip.shade.opacity = 0
            let depth = (a.paper.elevation + b.paper.elevation + c.paper.elevation + d.paper.elevation) / 4
            strip.front.zPosition = depth
            strip.back.zPosition = depth
            strip.shade.zPosition = depth + 0.01
        }
        updateCastShadow(progress: p)
        CATransaction.commit()
    }

    private func updateCastShadow(progress: CGFloat) {
        projectedOutline.removeAll(keepingCapacity: true)
        var maximumElevation: CGFloat = 0
        for point in shadowOutline {
            let pointOnPaper = vertex(at: point.x / leafWidth, y: point.y, progress: progress)
            let sample = pointOnPaper.paper
            maximumElevation = max(maximumElevation, sample.elevation)
            for direction: CGFloat in [-1, 1] {
                projectedOutline.append(HonbakoPageCurlGeometry.castShadow(sample, y: pointOnPaper.y,
                    hinge: hinge, sign: sign, lightDirection: direction))
            }
        }
        let lighting = HonbakoPageCurlGeometry.lightingEnvelope(progress: progress)
        castShadow.shadowPath = HonbakoPageCurlGeometry.shadowFootprint(projectedOutline)
        castShadow.shadowRadius = min(19, 2 + maximumElevation * 0.045)
        castShadow.shadowOpacity = Float(0.27 * lighting)
        let contact = CGRect(x: hinge - 1.5, y: 0, width: 3, height: bounds.height)
        contactShadow.shadowPath = CGPath(rect: contact, transform: nil)
        contactShadow.shadowRadius = 3
        contactShadow.shadowOpacity = Float(0.10 * lighting)
    }

    private func vertex(at fraction: CGFloat, y: CGFloat, progress: CGFloat) -> HonbakoPageCurlDeformation.Vertex {
        if paired, metalRenderer != nil {
            return HonbakoPageCurlDeformation.vertex(x: fraction * leafWidth, y: y, shape: shape, height: max(1, bounds.height))
        }
        let paper = paired ? HonbakoPageCurlGeometry.sample(at: fraction, progress: progress, width: leafWidth)
            : HonbakoPageCurlGeometry.singlePageSample(at: fraction, progress: progress, width: leafWidth)
        return .init(paper: paper, y: y)
    }

    func beginDragging(at point: CGPoint) {
        let x = (point.x - hinge) * sign
        deformation.grip = CGPoint(x: min(leafWidth, max(leafWidth * 0.35, x)),
            y: min(bounds.height, max(0, point.y)))
        deformation.verticalBend = 0
        dragOffset = .zero
        lastDrag = .zero
        deformation.tilt = deformation.targetTilt
        deformation.tightness = 1
        dynamics = HonbakoPageCurlDynamics(tilt: deformation.targetTilt)
    }

    var dragDistance: CGFloat { paired ? max(1, deformation.grip.x * 2) : max(1, bounds.width * 0.75) }

    func drag(translation: CGPoint) -> CGFloat {
        lastDrag = translation
        return resolveDrag()
    }

    func resolveDrag() -> CGFloat {
        let travel = CGPoint(x: lastDrag.x + dragOffset.x, y: lastDrag.y + dragOffset.y)
        guard paired else { return min(1, max(0, travel.x * (rightToLeft ? -1 : 1) / dragDistance)) }
        deformation.verticalBend = travel.y.isFinite ? travel.y : 0
        return deformation.progress(horizontalTranslation: travel.x * sign)
    }

    func catchDragging(translation: CGPoint, progress: CGFloat) {
        let p = min(1, max(0, progress))
        lastDrag = translation
        if paired {
            dragOffset = CGPoint(x: deformation.horizontalTranslation(progress: p) * sign - translation.x,
                                 y: deformation.verticalBend - translation.y)
        } else {
            dragOffset = CGPoint(x: p * dragDistance * (rightToLeft ? -1 : 1) - translation.x, y: -translation.y)
        }
    }

    func progressRate(at progress: CGFloat, velocity: CGFloat) -> CGFloat {
        guard velocity.isFinite else { return 0 }
        guard paired else { return velocity / dragDistance }
        let travel = deformation.horizontalTranslation(progress: min(1, max(0, progress))), step: CGFloat = 2
        let slope = (deformation.progress(horizontalTranslation: travel - step)
            - deformation.progress(horizontalTranslation: travel + step)) / (2 * step)
        return velocity * (slope > 0 ? min(slope, 4 / dragDistance) : 1 / dragDistance)
    }

    @discardableResult
    func advance(by interval: CFTimeInterval, progress: CGFloat) -> Bool {
        guard paired, interval > 0 else { return false }
        var state = dynamics ?? HonbakoPageCurlDynamics(tilt: deformation.targetTilt, progress: progress)
        state.advance(targetTilt: deformation.targetTilt, progress: progress, by: interval)
        dynamics = state
        let moved = abs(state.tilt.value - (deformation.tilt ?? state.tilt.value)) > 0.00002
            || abs(state.tightness.value - deformation.tightness) > 0.00002
        deformation.tilt = state.tilt.value
        deformation.tightness = state.tightness.value
        return moved
    }

    func becomeTrailingLeaf() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundColor = .clear
        isOpaque = false
        revealed.isHidden = true
        handoffPaper.isHidden = true
        metalRenderer?.didRenderFirstFrame = nil
        spine?.isHidden = true
        CATransaction.commit()
    }

    private static func outline(in rect: CGRect, bindingEdge: ReaderBookSpineView.BindingEdge) -> [CGPoint] {
        var points: [CGPoint] = []
        var current = CGPoint.zero
        let path = ReaderBookSpineView.pagePath(in: rect, bindingEdge: bindingEdge)
        path.applyWithBlock { pointer in
            let element = pointer.pointee
            switch element.type {
                case .moveToPoint:
                    current = element.points[0]
                    points.append(current)
                case .addLineToPoint:
                    let start = current
                    let end = element.points[0]
                    let count = max(1, Int(ceil(abs(end.x - start.x) / max(1, rect.width) * 56)))
                    for step in 1...count {
                        let t = CGFloat(step) / CGFloat(count)
                        points.append(CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
                    }
                    current = end
                case .addCurveToPoint:
                    let start = current
                    let a = element.points[0]
                    let b = element.points[1]
                    let end = element.points[2]
                    for step in 1...12 {
                        let t = CGFloat(step) / 12
                        let inverse = 1 - t
                        points.append(CGPoint(x: inverse * inverse * inverse * start.x + 3 * inverse * inverse * t * a.x + 3 * inverse * t * t * b.x + t * t * t * end.x,
                                              y: inverse * inverse * inverse * start.y + 3 * inverse * inverse * t * a.y + 3 * inverse * t * t * b.y + t * t * t * end.y))
                    }
                    current = end
                case .closeSubpath: break
                case .addQuadCurveToPoint: break
                @unknown default: break
            }
        }
        return points
    }

    private static func oriented(_ image: UIImage, mirrored mirrors: Bool) -> UIImage {
        mirrors ? mirrored(image) : image
    }

    private static func mirrored(_ image: UIImage) -> UIImage {
        UIGraphicsImageRenderer(size: image.size, format: image.imageRendererFormat).image { context in
            context.cgContext.translateBy(x: image.size.width, y: 0)
            context.cgContext.scaleBy(x: -1, y: 1)
            image.draw(at: .zero)
        }
    }

    private static func reversePaper(_ image: UIImage) -> UIImage {
        UIGraphicsImageRenderer(size: image.size, format: image.imageRendererFormat).image { context in
            let rect = CGRect(origin: .zero, size: image.size)
            context.cgContext.addPath(ReaderBookSpineView.pagePath(in: rect))
            context.cgContext.clip()
            HonbakoPaperSurface.backgroundColor.setFill()
            context.fill(rect)
            context.cgContext.translateBy(x: image.size.width, y: 0)
            context.cgContext.scaleBy(x: -1, y: 1)
            image.draw(at: .zero, blendMode: .multiply, alpha: 0.055)
        }
    }
}
