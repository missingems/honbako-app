import QuartzCore
import UIKit

@MainActor
protocol HonbakoBookOpeningStage: UIView {
    var completedFrames: Int { get }
    var completedProgress: CGFloat? { get }
    var completedSourceFrame: CGRect? { get }
    func draw(progress: CGFloat, source: CGRect, paperFrame: CGRect?, deltaTime: TimeInterval) -> Bool
    func containsBook(at point: CGPoint) -> Bool
}

extension HonbakoBookOpeningStage {
    func draw(progress: CGFloat, source: CGRect, deltaTime: TimeInterval) -> Bool {
        draw(progress: progress, source: source, paperFrame: nil, deltaTime: deltaTime)
    }
}

extension HonbakoBookStageView: HonbakoBookOpeningStage {}

final class HonbakoThickBookStageView: UIView, HonbakoBookOpeningStage {
    static let depthRatio: CGFloat = 0.075
    static let boardRatio: CGFloat = 0.008
    static let maximumTurn: CGFloat = 18 * .pi / 180

    private let book = CATransformLayer()
    private let stationaryPage = CALayer()
    private let backBoard = CALayer()
    private let foreEdge = CALayer()
    private let topEdge = CALayer()
    private let bottomEdge = CALayer()
    private let spine = CALayer()
    private let hinge = CATransformLayer()
    private let front = CALayer()
    private let back = CALayer()
    private let backGhost = CALayer()
    private let coverEdge = CALayer()
    private let prints: HonbakoClosingPrints
    private let paired: Bool
    private let rightToLeft: Bool
    private let centeredClose: Bool
    private(set) var completedFrames = 0
    private(set) var completedProgress: CGFloat?
    private(set) var completedSourceFrame: CGRect?
    private var visibleBookFrame = CGRect.zero

    init(frame: CGRect, cover: UIImage?, spread: UIImage, paired: Bool, rightToLeft: Bool = false, centeredClose: Bool = false,
         paper: UIColor = .white) {
        self.paired = paired
        self.rightToLeft = rightToLeft
        self.centeredClose = centeredClose
        prints = HonbakoClosingPrints(of: Self.upright(spread).cgImage)
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        let coverImage = Self.upright(cover ?? spread).cgImage
        if paired { stationaryPage.contentsRect = HonbakoBookMotion.spreadCrop(left: rightToLeft) }
        stationaryPage.backgroundColor = paper.cgColor
        front.contents = coverImage
        front.backgroundColor = UIColor.white.cgColor
        front.isDoubleSided = false
        front.contentsGravity = .resizeAspectFill
        front.masksToBounds = true
        if paired {
            back.contentsRect = HonbakoBookMotion.spreadCrop(left: !rightToLeft)
        }
        back.backgroundColor = paper.cgColor
        back.isDoubleSided = false
        if !paired, let cover = coverImage {
            backGhost.contents = HonbakoPaperShowThrough.coverGhost(of: cover)
            backGhost.contentsGravity = .resize
            back.addSublayer(backGhost)
        }
        spine.contents = coverImage
        spine.contentsRect = CGRect(x: rightToLeft ? 0.97 : 0, y: 0, width: 0.03, height: 1)
        spine.backgroundColor = UIColor(white: 0.2, alpha: 1).cgColor
        coverEdge.contents = coverImage
        coverEdge.contentsRect = CGRect(x: rightToLeft ? 0 : 0.97, y: 0, width: 0.03, height: 1)
        coverEdge.backgroundColor = UIColor(white: 0.2, alpha: 1).cgColor
        backBoard.contents = coverImage
        backBoard.contentsRect = CGRect(x: 0.9, y: 0, width: 0.1, height: 1)
        backBoard.backgroundColor = UIColor(white: 0.2, alpha: 1).cgColor
        foreEdge.contents = Self.pageEdges(vertical: true)
        topEdge.contents = Self.pageEdges(vertical: false)
        bottomEdge.contents = topEdge.contents
        [stationaryPage, front, back, spine, coverEdge, foreEdge, topEdge, bottomEdge].forEach {
            $0.contentsGravity = $0 === front ? .resizeAspectFill : .resize
            $0.minificationFilter = .trilinear
            $0.magnificationFilter = .linear
            $0.allowsEdgeAntialiasing = true
        }
        prints.show(sharp: true, on: paired ? [stationaryPage, back] : [stationaryPage])
        book.anchorPoint = CGPoint(x: rightToLeft ? 1 : 0, y: 0.5)
        hinge.anchorPoint = book.anchorPoint
        [foreEdge, spine, coverEdge].forEach { $0.anchorPoint = CGPoint(x: 0, y: 0.5) }
        [topEdge, bottomEdge].forEach { $0.anchorPoint = CGPoint(x: 0.5, y: 0) }
        [backBoard, foreEdge, topEdge, bottomEdge, stationaryPage, spine, hinge].forEach(book.addSublayer)
        [back, front, coverEdge].forEach(hinge.addSublayer)
        layer.addSublayer(book)
        accessibilityIdentifier = "Honbako.Book.OpeningStage"
        isAccessibilityElement = true
        accessibilityLabel = centeredClose ? String(localized: "Close") : String(localized: "Opening book")
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func draw(progress: CGFloat, source: CGRect, paperFrame: CGRect?, deltaTime _: TimeInterval) -> Bool {
        guard bounds.width > 1, bounds.height > 1 else { return false }
        let requested = min(1, max(0, progress))
        let centered = centeredClose ? HonbakoBookPinchPose(progress: requested, origin: source, viewport: bounds) : nil
        let value = centered.map { 1 - $0.fold } ?? requested
        let frame = centered.map {
            HonbakoBookMotion.paperFrame(source: $0.coverFrame, destination: bounds, paired: paired,
                                         rightToLeft: rightToLeft, progress: value)
        } ?? paperFrame ?? HonbakoBookMotion.paperFrame(source: source, destination: bounds, paired: paired,
                                                       rightToLeft: rightToLeft, progress: value)
        let leaf = HonbakoBookMotion.stationaryLeaf(in: frame, paired: paired, rightToLeft: rightToLeft)
        visibleBookFrame = HonbakoBookMotion.visiblePaper(in: leaf, rightToLeft: rightToLeft, progress: value)

        let flatten = Self.smooth(value / 0.85)
        let depth = leaf.height * Self.depthRatio * (1 - flatten)
        let board = leaf.height * Self.boardRatio * (1 - flatten)
        let turn = Self.maximumTurn * sin(.pi * min(1, value / 0.6))
        let width = leaf.width, height = leaf.height
        let binding = rightToLeft ? width : 0
        let foreEdgeX = width - binding
        let turnSign: CGFloat = rightToLeft ? 1 : -1

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / max(600, bounds.height * 2.2)
        layer.sublayerTransform = perspective

        book.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        book.position = CGPoint(x: HonbakoBookMotion.bindingX(in: leaf, rightToLeft: rightToLeft), y: leaf.midY)
        book.transform = CATransform3DMakeRotation(turnSign * turn, 0, 1, 0)

        prints.show(sharp: height > bounds.height * HonbakoClosingPrints.sharpAbove, on: paired ? [stationaryPage, back] : [stationaryPage])
        stationaryPage.frame = book.bounds
        backBoard.frame = book.bounds
        backBoard.transform = CATransform3DMakeTranslation(0, 0, -(depth + board))
        foreEdge.bounds = CGRect(x: 0, y: 0, width: depth, height: height)
        foreEdge.position = CGPoint(x: foreEdgeX, y: height / 2)
        foreEdge.transform = CATransform3DMakeRotation(.pi / 2, 0, 1, 0)
        for (edge, y) in [(topEdge, CGFloat(0)), (bottomEdge, height)] {
            edge.bounds = CGRect(x: 0, y: 0, width: width, height: depth)
            edge.position = CGPoint(x: width / 2, y: y)
            edge.transform = CATransform3DMakeRotation(-.pi / 2, 1, 0, 0)
        }
        spine.bounds = CGRect(x: 0, y: 0, width: depth + board * 2, height: height)
        spine.position = CGPoint(x: binding, y: height / 2)
        spine.transform = CATransform3DConcat(CATransform3DMakeRotation(.pi / 2, 0, 1, 0), CATransform3DMakeTranslation(0, 0, board))
        let hidesDepth = depth < 0.5
        [foreEdge, topEdge, bottomEdge, spine, backBoard, coverEdge].forEach { $0.isHidden = hidesDepth }

        hinge.bounds = book.bounds
        hinge.position = CGPoint(x: binding, y: height / 2)
        hinge.transform = CATransform3DMakeRotation(turnSign * .pi * value, 0, 1, 0)
        front.bounds = hinge.bounds
        front.position = CGPoint(x: width / 2, y: height / 2)
        front.transform = CATransform3DMakeTranslation(0, 0, board + 0.01)
        back.bounds = hinge.bounds
        if let image = backGhost.contents.map({ $0 as! CGImage }) {
            let ghost = HonbakoPaperShowThrough.coverGhostFrame(
                in: back.bounds, coverAspect: CGFloat(image.width) / CGFloat(max(1, image.height)), rightToLeft: rightToLeft)
            let shown = ghost.intersection(back.bounds)
            backGhost.frame = shown.isNull ? .zero : shown
            backGhost.contentsRect = shown.isNull || ghost.width < 1 ? CGRect(x: 0, y: 0, width: 1, height: 1)
                : CGRect(x: (shown.minX - ghost.minX) / ghost.width, y: 0, width: shown.width / ghost.width, height: 1)
        }
        back.position = front.position
        back.transform = CATransform3DConcat(CATransform3DMakeRotation(.pi, 0, 1, 0), CATransform3DMakeTranslation(0, 0, 0.005))
        coverEdge.bounds = CGRect(x: 0, y: 0, width: board, height: height)
        coverEdge.position = CGPoint(x: foreEdgeX, y: height / 2)
        coverEdge.transform = CATransform3DConcat(CATransform3DMakeRotation(.pi / 2, 0, 1, 0), CATransform3DMakeTranslation(0, 0, board))
        CATransaction.commit()

        completedFrames += 1
        completedProgress = requested
        completedSourceFrame = source
        accessibilityValue = "\(Int(requested * 100)) percent"
        return true
    }

    func containsBook(at point: CGPoint) -> Bool { visibleBookFrame.contains(point) }

    private static func smooth(_ value: CGFloat) -> CGFloat {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }

    private static let edgeCache = NSCache<NSNumber, CGImage>()

    static func pageEdges(vertical: Bool) -> CGImage? {
        let key = NSNumber(value: vertical)
        if let cached = edgeCache.object(forKey: key) { return cached }
        let size = CGSize(width: 48, height: 48)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for index in stride(from: 0, to: 48, by: 2) {
                UIColor(white: 0, alpha: index.isMultiple(of: 6) ? 0.07 : 0.035).setFill()
                context.fill(vertical ? CGRect(x: CGFloat(index), y: 0, width: 1, height: size.height)
                                      : CGRect(x: 0, y: CGFloat(index), width: size.width, height: 1))
            }
        }.cgImage
        if let image { edgeCache.setObject(image, forKey: key) }
        return image
    }

    private static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
