import IOSurface
import QuartzCore
import UIKit

@MainActor
final class HonbakoClosingPrints {
    static let sharpAbove: CGFloat = 0.7
    private let sharp: IOSurface?
    private var small: CGImage?
    private var showsSharp: Bool?

    init(of print: CGImage?) {
        sharp = print.flatMap(HonbakoScreenPrint.surface(of:))
        guard let print else { return }
        small = HonbakoScreenPrint.madeFlight(of: print)
        guard small == nil else { return }
        Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated) { HonbakoScreenPrint.flight(of: print) }.value
            self?.small = made
        }
    }

    func show(sharp wantsSharp: Bool, on layers: [CALayer]) {
        let wantsSharp = sharp != nil && (wantsSharp || small == nil)
        guard wantsSharp != showsSharp else { return }
        showsSharp = wantsSharp
        for layer in layers {
            layer.contents = wantsSharp ? sharp as Any? : small as Any?
            layer.minificationFilter = wantsSharp ? .linear : .trilinear
        }
    }
}

final class HonbakoBookStageView: UIView {
    private let stationaryPage = CALayer()
    private let hinge = CATransformLayer()
    private let front = CALayer()
    private let back = CALayer()
    private let backGhost = CALayer()
    private let prints: HonbakoClosingPrints
    private let paired: Bool
    private let rightToLeft: Bool
    private let centeredClose: Bool
    private(set) var draws = 0
    private(set) var completedFrames = 0
    private(set) var completedProgress: CGFloat?
    private(set) var completedSourceFrame: CGRect?
    private var visibleBookFrame = CGRect.zero
    private var lastAccessibilityPercent: Int?

    init(frame: CGRect, cover: UIImage?, spread: UIImage, paired: Bool, rightToLeft: Bool = false,
         closedPose _: HonbakoGridBookPose? = nil, centeredClose: Bool = false, paper: UIColor = .white) throws {
        self.paired = paired
        self.rightToLeft = rightToLeft
        self.centeredClose = centeredClose
        prints = HonbakoClosingPrints(of: Self.upright(spread).cgImage)
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        stationaryPage.name = "Honbako.Book.StationaryLeaf"
        hinge.name = "Honbako.Book.CoverHinge"
        if paired { stationaryPage.contentsRect = HonbakoBookMotion.spreadCrop(left: rightToLeft) }
        stationaryPage.backgroundColor = paper.cgColor
        front.contents = Self.upright(cover ?? spread).cgImage
        front.backgroundColor = UIColor.white.cgColor
        front.isDoubleSided = false
        front.zPosition = 0.01
        if paired {
            back.contentsRect = HonbakoBookMotion.spreadCrop(left: !rightToLeft)
        }
        back.backgroundColor = paper.cgColor
        back.isDoubleSided = false
        if !paired, let cover = Self.upright(cover ?? spread).cgImage {
            backGhost.contents = HonbakoPaperShowThrough.coverGhost(of: cover)
            backGhost.contentsGravity = .resize
            back.addSublayer(backGhost)
        }
        back.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
        back.zPosition = -0.01
        [stationaryPage, front, back].forEach {
            $0.contentsGravity = .resize
            $0.minificationFilter = .trilinear
            $0.magnificationFilter = .linear
            $0.allowsEdgeAntialiasing = true
        }
        front.contentsGravity = .resizeAspectFill
        front.masksToBounds = true
        prints.show(sharp: true, on: paired ? [stationaryPage, back] : [stationaryPage])
        hinge.anchorPoint = CGPoint(x: rightToLeft ? 1 : 0, y: 0.5)
        layer.addSublayer(stationaryPage)
        layer.addSublayer(hinge)
        hinge.addSublayer(front)
        hinge.addSublayer(back)
        accessibilityIdentifier = "Honbako.Book.OpeningStage"
        isAccessibilityElement = true
        accessibilityLabel = centeredClose ? String(localized: "Close") : String(localized: "Opening book")
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func draw(progress: CGFloat, source: CGRect, paperFrame: CGRect? = nil, deltaTime _: TimeInterval) -> Bool {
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        prints.show(sharp: leaf.height > bounds.height * HonbakoClosingPrints.sharpAbove, on: paired ? [stationaryPage, back] : [stationaryPage])
        stationaryPage.frame = leaf
        hinge.bounds = CGRect(origin: .zero, size: leaf.size)
        hinge.position = CGPoint(x: HonbakoBookMotion.bindingX(in: leaf, rightToLeft: rightToLeft), y: leaf.midY)
        front.bounds = hinge.bounds
        front.position = CGPoint(x: leaf.width / 2, y: leaf.height / 2)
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
        hinge.transform = CATransform3DMakeRotation((rightToLeft ? .pi : -.pi) * value, 0, 1, 0)
        CATransaction.commit()
        draws += 1
        completedFrames += 1
        completedProgress = requested
        completedSourceFrame = source
        let percent = Int(requested * 100)
        if lastAccessibilityPercent != percent {
            lastAccessibilityPercent = percent
            accessibilityValue = "\(percent) percent"
        }
        return true
    }

    func containsBook(at point: CGPoint) -> Bool { visibleBookFrame.contains(point) }

    private static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
