import QuartzCore
import UIKit

@MainActor
protocol HonbakoBookChoreographedStage: HonbakoBookOpeningStage {
    var choreography: HonbakoBookOpeningChoreography { get }
    var completedOpenness: CGFloat? { get }
    var completedPaperFrame: CGRect? { get }
    func draw(clock: CGFloat, source: CGRect) -> Bool
}

final class HonbakoBookRiffleStageView: UIView, HonbakoBookChoreographedStage {
    static let boardRatio: CGFloat = 0.018
    static let cardRatio: CGFloat = 0.003
    static let cardLipRatio: CGFloat = 0.006
    static func cover(thickness: CGFloat, soft: Bool = false) -> (board: CGFloat, lip: CGFloat) {
        if soft { return (cardRatio, 0) }
        let bound = HonbakoBookOpeningChoreography.binding(thickness: thickness)
        return (cardRatio + (boardRatio - cardRatio) * bound, cardLipRatio + (lipRatio - cardLipRatio) * bound)
    }
    static let strips = 16
    static let stackGap: CGFloat = 0.6
    private static let restingGap: CGFloat = 0.02
    private static let clearance: CGFloat = 2
    static let lipRatio: CGFloat = 0.02
    static let gutterReach: CGFloat = 0.375
    static func gutterFall(_ along: CGFloat) -> CGFloat {
        let out = along / gutterReach
        return out >= 1 ? 0 : pow(1 - max(0, out), 2.2)
    }
    private static func gutterShade(_ along: CGFloat) -> CGFloat {
        let out = along / gutterReach
        return out >= 1 ? 0 : 0.3 * pow(1 - max(0, out), 1.7)
    }
    private static func along(_ edge: Int) -> CGFloat { CGFloat(edge) / CGFloat(strips) }

    struct Shade {
        let layer: CAGradientLayer
        let bindingFirst: Bool

        init(bounds: CGRect, bindingFirst: Bool) {
            layer = CAGradientLayer()
            layer.frame = bounds
            (layer.startPoint, layer.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
            layer.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor]
            self.bindingFirst = bindingFirst
        }

        func set(binding: CGFloat, outer: CGFloat) {
            let near = UIColor(white: 0, alpha: min(1, max(0, binding))).cgColor
            let far = UIColor(white: 0, alpha: min(1, max(0, outer))).cgColor
            layer.colors = bindingFirst ? [near, far] : [far, near]
        }
    }
    private static let stripSize = CGSize(width: 64, height: 512)

    private(set) var choreography: HonbakoBookOpeningChoreography
    let paired: Bool
    let rightToLeft: Bool
    let paper: UIColor
    let soft: Bool
    private var coverStrips: [Strip] = []
    private var coverInside: (image: CGImage, aspect: CGFloat)?
    private var spreadImage: CGImage?
    private let landing = CALayer()
    private var earlierPages: [CGImage] = []
    private let leafAspect: CGFloat
    private let coverAspect: CGFloat
    private var spreadPrints: [CALayer] = []
    private let endpaper = CALayer()
    private let endpaperGhost = CALayer()
    private let book = CATransformLayer()
    private var unreadPage: [(layer: CALayer, shade: Shade)] = []
    private var readPage: [(layer: CALayer, shade: Shade)] = []
    private let openSpine = CALayer()
    private let spineArch = CAShapeLayer()
    private let headband = CAShapeLayer()
    private let unreadBlock: Sides
    private let readBlock: Sides
    private let backBoard = CALayer()
    private let backBoardEdges: Sides
    static let eyeDistance: CGFloat = 1.75
    static let fan: CGFloat = 0.6
    private let hinge = CATransformLayer()
    private let front = CALayer()
    private let back = CALayer()
    private let backShade = CALayer()
    private let frontBoardEdges: Sides
    private let spine = CALayer()
    private let spineCaps = [CALayer(), CALayer()]
    private let contactShadow = CAGradientLayer()
    private var leaves: [[Strip]] = []
    private var leafPaper: CGColor?
    private var paperStock: CGImage?
    private var ghosts: [(source: CGImage, crop: CGRect, ghost: CGImage?)] = []
    private(set) var ghostsMadeHere = 0
    private var leafEdge: Float = 0
    private(set) var completedFrames = 0
    private(set) var completedProgress: CGFloat?
    private(set) var completedSourceFrame: CGRect?
    private(set) var completedOpenness: CGFloat?
    private(set) var completedPaperFrame: CGRect?
    private(set) var completedPitch: CGFloat = 0
    var completedLeafFrame: CGRect? {
        completedPaperFrame.map { HonbakoBookMotion.stationaryLeaf(in: $0, paired: paired, rightToLeft: rightToLeft) }
    }
    private var held: Rendered?
    private var visibleBookFrame = CGRect.zero
    private var lastAccessibilityPercent: Int?

    private struct Strip {
        let container: CATransformLayer
        let frontPrint: CALayer
        let backPrint: CALayer
        var frontPrinted: Bool
        var backPrinted: Bool
        let frontShade: Shade
        let backShade: Shade
        let frontGhost: CALayer
        let backGhost: CALayer
        let frontPaper: CALayer
        let backPaper: CALayer
    }

    private struct Sides {
        let tail: CALayer
        let head: CALayer
        let fore = CALayer()
        init(shaped: Bool) {
            tail = shaped ? CAShapeLayer() : CALayer()
            head = shaped ? CAShapeLayer() : CALayer()
        }
        var all: [CALayer] { [tail, head, fore] }
    }

    private struct Rendered {
        var openness: CGFloat
        var pitch: CGFloat
        var rise: CGFloat
        var depth: CGFloat
        var lift: CGFloat
        var readShare: CGFloat
        var thickness: CGFloat
        var float: CGFloat = 0
        var turns: [[CGFloat]]
        var cover: [CGFloat]

        func scaled(by ratio: CGFloat) -> Rendered {
            Rendered(openness: openness * ratio, pitch: pitch * ratio, rise: rise * ratio, depth: depth * ratio,
                     lift: lift * ratio, readShare: readShare * ratio, thickness: thickness, float: float * ratio,
                     turns: turns.map { $0.map { $0 * ratio } }, cover: cover.map { $0 * ratio })
        }
    }

    init(frame: CGRect, cover: UIImage?, spread: UIImage?, title: String? = nil, paired: Bool, rightToLeft: Bool,
         choreography: HonbakoBookOpeningChoreography, paper: UIColor = .white, soft: Bool = false) {
        self.choreography = choreography
        self.soft = soft
        self.paired = paired
        self.rightToLeft = rightToLeft
        self.paper = paper
        let whole = spread.flatMap { Self.upright($0).cgImage }.map { Self.laid($0, on: paper) }
        let spreadImage = whole.map(HonbakoScreenPrint.flight(of:))
        self.spreadImage = spreadImage
        landing.contents = whole.flatMap(HonbakoScreenPrint.surface(of:))
        let coverImage = (cover ?? spread).flatMap { Self.upright($0).cgImage }
        let page = CGSize(width: max(1, frame.width) / (paired ? 2 : 1), height: max(1, frame.height))
        leafAspect = page.width / page.height
        coverAspect = coverImage.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? leafAspect
        let board = Self.boardColor(of: coverImage)
        let dark = Self.isDark(paper)
        let cream = UIColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 1)
        unreadBlock = Self.sides(color: cream, texture: true, shade: 0.06, rim: dark ? 0.9 : 0.27, opacity: dark ? 0.7 : 1)
        readBlock = Self.sides(color: cream, texture: true, shade: 0.06, rim: dark ? 0.9 : 0.27, opacity: dark ? 0.7 : 1)
        let boardEdge = soft ? UIColor(red: 0.93, green: 0.92, blue: 0.90, alpha: 1) : board
        backBoardEdges = Self.sides(color: boardEdge, texture: false, shade: 0.35, rim: dark ? 0.45 : 0.14, opacity: 1)
        frontBoardEdges = Self.sides(color: boardEdge, texture: false, shade: 0.35, rim: dark ? 0.45 : 0.14, opacity: 1)
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        let paperColor = paper.cgColor
        leafPaper = dark ? Self.lifted(paper).cgColor : paperColor
        paperStock = Self.distance(paper, .white) < 0.02 ? Self.paperStock(page: page) : nil
        leafEdge = dark ? 0.5 : 0

        for strip in 0..<Self.strips {
            let outer = strip == Self.strips - 1
            unreadPage.append(Self.pageStrip(image: spreadImage, paper: paperColor, towardRight: !rightToLeft,
                crop: Self.crop(strip: strip, onLeft: rightToLeft, paired: paired), outer: outer))
            readPage.append(Self.pageStrip(image: paired ? spreadImage : nil, paper: paperColor, towardRight: rightToLeft,
                crop: Self.crop(strip: strip, onLeft: !rightToLeft, paired: paired), outer: outer, pastBinding: paired && strip == 0))
        }
        readPage.forEach { $0.layer.isHidden = true }
        landing.name = "landing"
        landing.isHidden = true
        landing.contentsGravity = .resize
        landing.minificationFilter = .linear
        landing.magnificationFilter = .linear
        spreadPrints = unreadPage.map(\.layer) + (paired ? readPage.map(\.layer) : [])
        front.contents = coverImage
        front.backgroundColor = UIColor.white.cgColor
        front.isDoubleSided = false
        front.masksToBounds = true
        back.backgroundColor = Self.lining(board, paper: paper).cgColor
        back.borderColor = board.cgColor
        endpaper.backgroundColor = (dark ? Self.lifted(paper) : paper).cgColor
        endpaper.name = "endpaper"
        if let paperStock {
            endpaper.contents = paperStock
            endpaper.contentsGravity = .resize
        }
        endpaperGhost.name = "endpaperGhost"
        endpaperGhost.contents = coverImage.flatMap { HonbakoPaperShowThrough.coverGhost(of: $0, dark: dark) }
        endpaperGhost.contentsGravity = .resize
        endpaperGhost.magnificationFilter = .linear
        endpaper.addSublayer(endpaperGhost)
        back.addSublayer(endpaper)
        backShade.backgroundColor = UIColor.black.cgColor
        backShade.opacity = 0
        back.addSublayer(backShade)
        back.isDoubleSided = false
        back.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
        [front, back].forEach {
            $0.contentsGravity = .resize
            $0.minificationFilter = .trilinear
            $0.magnificationFilter = .linear
            $0.allowsEdgeAntialiasing = true
        }
        front.contentsGravity = .resizeAspectFill
        backBoard.backgroundColor = board.cgColor
        backBoard.isHidden = true
        spine.backgroundColor = board.cgColor
        [backBoard, spine, openSpine].forEach { $0.allowsEdgeAntialiasing = true }
        spine.anchorPoint = CGPoint(x: 0, y: 0.5)
        spine.isHidden = true
        let spineShade = CALayer()
        spineShade.backgroundColor = UIColor.black.cgColor
        spineShade.opacity = 0.25
        spineShade.name = "shade"
        spine.addSublayer(spineShade)
        openSpine.backgroundColor = board.cgColor
        openSpine.isHidden = true
        spineArch.fillColor = (soft ? UIColor(red: 0.80, green: 0.78, blue: 0.73, alpha: 1) : Self.deepened(board)).cgColor
        spineArch.name = "spineArch"
        spineArch.anchorPoint = CGPoint(x: 0.5, y: 0)
        spineArch.contentsScale = 3
        spineArch.isHidden = true
        for (band, color, dash) in soft ? [] : [(headband, UIColor(red: 0.93, green: 0.88, blue: 0.76, alpha: 1), nil),
                                    (CAShapeLayer(), board, [1.6, 1.6] as [NSNumber])] {
            band.fillColor = nil
            band.strokeColor = color.cgColor
            band.lineWidth = 2.4
            band.lineDashPattern = dash
            band.name = "band"
            band.contentsScale = 3
            spineArch.addSublayer(band)
        }
        for cap in spineCaps {
            cap.backgroundColor = board.cgColor
            cap.allowsEdgeAntialiasing = true
            cap.anchorPoint = CGPoint(x: 0.5, y: 0)
            cap.isHidden = true
            let shade = CALayer()
            shade.backgroundColor = UIColor.black.cgColor
            shade.opacity = 0.12
            cap.addSublayer(shade)
        }

        let none = UIColor.black.withAlphaComponent(0).cgColor
        contactShadow.type = .radial
        contactShadow.colors = [UIColor.black.withAlphaComponent(0.6).cgColor, none]
        (contactShadow.startPoint, contactShadow.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
        contactShadow.opacity = 0
        layer.addSublayer(contactShadow)
        hinge.anchorPoint = CGPoint(x: rightToLeft ? 1 : 0, y: 0.5)
        ([backBoard, openSpine, spineArch] + spineCaps + backBoardEdges.all + unreadBlock.all + readBlock.all + unreadPage.map(\.layer)
            + [hinge]).forEach(book.addSublayer)
        ([back, front, spine] + frontBoardEdges.all).forEach(hinge.addSublayer)
        readPage.forEach { book.addSublayer($0.layer) }
        if soft { bendCover(coverImage, dark: dark) }
        buildLeaves()
        book.addSublayer(landing)
        layer.addSublayer(book)
        accessibilityIdentifier = "Honbako.Book.OpeningStage"
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Opening book")
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    private func bendCover(_ art: CGImage?, dark: Bool) {
        front.isHidden = true
        back.isHidden = true
        let aspect = max(coverAspect, leafAspect) * 1.05, height: CGFloat = 900
        let size = CGSize(width: (height * aspect).rounded(), height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let inside = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let whole = CGRect(origin: .zero, size: size)
            UIColor(cgColor: leafPaper ?? paper.cgColor).setFill()
            context.fill(whole)
            if let paperStock { UIImage(cgImage: paperStock).draw(in: whole) }
            if let art, let ghost = HonbakoPaperShowThrough.coverGhost(of: art, dark: dark) {
                UIImage(cgImage: ghost).draw(in: HonbakoPaperShowThrough.coverGhostFrame(in: whole, coverAspect: coverAspect,
                                                                                         rightToLeft: rightToLeft))
            }
        }
        coverInside = inside.cgImage.map { ($0, size.width / size.height) }
        let white = UIColor.white.cgColor
        for strip in 0..<Self.strips {
            let container = CATransformLayer()
            container.name = "cover"
            container.bounds = CGRect(origin: .zero, size: Self.stripSize)
            container.anchorPoint = CGPoint(x: rightToLeft ? 1 : 0, y: 0.5)
            let outer = strip == Self.strips - 1, whole = Self.wholePage
            let front = face(image: art, ghost: nil, crop: whole, paper: white, outer: outer, foreEdge: nil, bindingFirst: !rightToLeft)
            let back = face(image: coverInside?.image, ghost: nil, crop: whole, paper: white, outer: outer, foreEdge: nil,
                            bindingFirst: rightToLeft)
            back.layer.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
            front.layer.contents = nil
            back.layer.contents = nil
            if art != nil { front.layer.backgroundColor = nil }
            back.layer.backgroundColor = nil
            container.addSublayer(front.layer)
            container.addSublayer(back.layer)
            book.addSublayer(container)
            coverStrips.append(Strip(container: container, frontPrint: front.print, backPrint: back.print, frontPrinted: true, backPrinted: true,
                                     frontShade: front.shade, backShade: back.shade, frontGhost: front.ghost, backGhost: back.ghost,
                                     frontPaper: front.layer, backPaper: back.layer))
        }
    }

    private static func coverCrop(_ share: ClosedRange<CGFloat>, cover: CGFloat, image aspect: CGFloat, fromBinding: Bool,
                                  bindingOnRight: Bool) -> CGRect {
        let wide = min(1, cover / max(0.01, aspect)), tall = fromBinding ? 1 : min(1, aspect / max(0.01, cover))
        let from = bindingOnRight ? 1 - share.upperBound : share.lowerBound
        let start = fromBinding ? (bindingOnRight ? 1 - wide : 0) : (1 - wide) / 2
        return CGRect(x: start + from * wide, y: (1 - tall) / 2, width: (share.upperBound - share.lowerBound) * wide, height: tall)
    }

    private func layCover(_ turns: [CGFloat], from start: CGPoint, side: CGFloat, width: CGFloat, height: CGFloat, openness: CGFloat) {
        let stripWidth = width / CGFloat(Self.strips), aspect = width / max(1, height)
        var point = start
        func at(_ values: [CGFloat], _ edge: Int) -> CGFloat { (values[max(0, edge - 1)] + values[min(values.count - 1, edge)]) / 2 }
        let lean = turns.map { abs(sin(.pi * $0)) }
        let curl = turns.indices.map { min(1, abs(turns[max(0, $0 - 1)] - turns[$0]) * .pi * 0.275 * CGFloat(Self.strips)) }
        for (strip, layers) in coverStrips.enumerated() {
            let angle = CGFloat.pi * turns[strip]
            let next = CGPoint(x: point.x + side * stripWidth * cos(angle), y: point.y + stripWidth * sin(angle))
            layers.container.position = CGPoint(x: 0, y: height / 2)
            layers.container.transform = CATransform3DConcat(CATransform3DConcat(
                CATransform3DMakeScale((stripWidth + 0.7) / Self.stripSize.width, height / Self.stripSize.height, 1),
                CATransform3DMakeRotation(-side * angle, 0, 1, 0)), CATransform3DMakeTranslation(point.x, 0, point.y))
            let share = Self.along(strip)...Self.along(strip + 1)
            layers.frontPrint.contentsRect = Self.coverCrop(share, cover: aspect, image: coverAspect, fromBinding: false, bindingOnRight: rightToLeft)
            layers.backPrint.contentsRect = Self.coverCrop(share, cover: aspect, image: coverInside?.aspect ?? aspect, fromBinding: true,
                                                           bindingOnRight: !rightToLeft)
            func dark(_ edge: Int, _ bend: CGFloat) -> CGFloat { 0.24 * at(lean, edge) + bend * at(curl, edge) }
            layers.frontShade.set(binding: dark(strip, 0.14), outer: dark(strip + 1, 0.14))
            let own = 0.3 * (1 - openness)
            layers.backShade.set(binding: dark(strip, 0.2) * 0.8 + own, outer: dark(strip + 1, 0.2) * 0.8 + own)
            point = next
        }
    }

    private func buildLeaves() {
        leaves.joined().forEach { $0.container.removeFromSuperlayer() }
        let pages = Set(unreadPage.map { ObjectIdentifier($0.layer) } + readPage.map { ObjectIdentifier($0.layer) })
        spreadPrints.removeAll { !pages.contains(ObjectIdentifier($0)) }
        leaves = []
        let count = choreography.leafCount
        let faces = Self.earlierPageFaces(leafCount: count, paired: paired)
        for index in 0..<count {
            let leaf = (0..<Self.strips).map { strip in
                makeStrip(strip, faces: faces[index], isLast: index == count - 1, paper: leafPaper ?? paper.cgColor)
            }
            if let above = readPage.first?.layer {
                leaf.forEach { book.insertSublayer($0.container, below: above) }
            } else {
                leaf.forEach { book.addSublayer($0.container) }
            }
            leaves.append(leaf)
        }
        held = nil
    }

    func matches(paired: Bool, rightToLeft: Bool, paper: UIColor) -> Bool {
        self.paired == paired && self.rightToLeft == rightToLeft && Self.isDark(self.paper) == Self.isDark(paper)
            && Self.distance(self.paper, paper) < 0.06
    }


    func supply(spread: UIImage, animated: Bool = true) {
        supply(Self.prints(spread: spread, pages: nil, recipe: printRecipe), animated: animated)
    }

    func supply(pages: [UIImage], animated: Bool = true) {
        supply(Self.prints(spread: nil, pages: pages, recipe: printRecipe), animated: animated)
    }

    struct PrintRecipe: @unchecked Sendable, Equatable {
        let aspect: CGFloat
        let paper: UIColor
        let paired: Bool
        let rightToLeft: Bool
    }

    var printRecipe: PrintRecipe {
        PrintRecipe(aspect: leafAspect, paper: leafPaper.map(UIColor.init(cgColor:)) ?? paper, paired: paired,
                    rightToLeft: rightToLeft)
    }

    struct Prints: @unchecked Sendable {
        let recipe: PrintRecipe
        let spread: CGImage?
        let landing: IOSurface?
        let pages: [CGImage]?
        let ghosts: [(source: CGImage, crop: CGRect, ghost: CGImage?)]
    }

    nonisolated static func prints(spread: UIImage?, pages: [UIImage]?, recipe: PrintRecipe) -> Prints {
        let whole = spread.flatMap { upright($0).cgImage }.map { laid($0, on: recipe.paper) }
        let image = whole.map(HonbakoScreenPrint.flight(of:))
        let pages = pages.map { Array($0.prefix(earlierPageLimit)) }
        let half = facingHalf(rightToLeft: recipe.rightToLeft)
        let made = concurrently(count: (pages?.count ?? 0) + 1) { index -> (page: CGImage?, ghost: CGImage?) in
            guard index > 0 else {
                return (nil, recipe.paired ? image.flatMap { HonbakoPaperShowThrough.ghost(of: $0, crop: half) } : nil)
            }
            let page = pages.flatMap { leafPrint($0[index - 1], aspect: recipe.aspect, paper: recipe.paper, height: index <= 4 ? 900 : 640) }
            return (page, page.flatMap { HonbakoPaperShowThrough.ghost(of: $0, crop: wholePage) })
        }
        let printed = made.dropFirst().compactMap { one in one.page.map { (page: $0, ghost: one.ghost) } }
        let fitted = pages.map { _ in printed.map(\.page) }
        var ghosts: [(source: CGImage, crop: CGRect, ghost: CGImage?)] = []
        if let image, recipe.paired { ghosts.append((image, half, made[0].ghost)) }
        ghosts += printed.map { (source: $0.page, crop: wholePage, ghost: $0.ghost) }
        return Prints(recipe: recipe, spread: image, landing: whole.flatMap(HonbakoScreenPrint.surface(of:)), pages: fitted, ghosts: ghosts)
    }

    nonisolated static func concurrently<T>(count: Int, _ body: (Int) -> T) -> [T] {
        var results = [T?](repeating: nil, count: count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: count) { index in
            let result = body(index)
            lock.withLock { results[index] = result }
        }
        return results.compactMap { $0 }
    }

    func supply(_ prints: Prints, animated: Bool = true, pagesAnimated: Bool? = nil) {
        guard prints.recipe == printRecipe else {
            return supply(Self.prints(spread: prints.spread.map { UIImage(cgImage: $0) },
                                      pages: prints.pages.map { $0.map { UIImage(cgImage: $0) } }, recipe: printRecipe),
                          animated: animated, pagesAnimated: pagesAnimated)
        }
        let pagesAnimated = pagesAnimated ?? animated
        for made in prints.ghosts where !ghosts.contains(where: { $0.source === made.source && $0.crop == made.crop }) {
            ghosts.append(made)
        }
        if ghosts.count > 48 { ghosts.removeFirst(ghosts.count - 48) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image = prints.spread {
            spreadImage = image
            for layer in spreadPrints { show(image, on: layer, animated: animated) }
            show(prints.landing, on: landing, animated: animated)
            for page in unreadPage + (paired ? readPage : []) { page.layer.backgroundColor = nil }
            if paired, let landing = leaves.last {
                landing.forEach { showPaper(false, on: $0.backPaper, under: $0.backGhost) }
            }
        }
        if let pages = prints.pages, !pages.isEmpty || !earlierPages.isEmpty {
            earlierPages = pages
            let faces = Self.earlierPageFaces(leafCount: leaves.count, paired: paired)
            for (index, strips) in leaves.enumerated() {
                let front = faces[index].front.flatMap { $0 < pages.count ? pages[$0] : nil }
                let back = faces[index].back.flatMap { $0 < pages.count ? pages[$0] : nil }
                for strip in strips.indices {
                    if faces[index].front != nil { show(front, on: strips[strip].frontPrint, animated: pagesAnimated) }
                    if faces[index].back != nil { show(back, on: strips[strip].backPrint, animated: pagesAnimated) }
                    if faces[index].front != nil {
                        leaves[index][strip].frontPrinted = front != nil
                        showPaper(front == nil, on: strips[strip].frontPaper, under: strips[strip].frontGhost)
                    }
                    if faces[index].back != nil {
                        leaves[index][strip].backPrinted = back != nil
                        showPaper(back == nil, on: strips[strip].backPaper, under: strips[strip].backGhost)
                    }
                }
            }
        }
        updateGhosts()
        CATransaction.commit()
    }

    private nonisolated static let wholePage = CGRect(x: 0, y: 0, width: 1, height: 1)

    private nonisolated static func facingHalf(rightToLeft: Bool) -> CGRect {
        CGRect(x: rightToLeft ? 0.5 : 0, y: 0, width: 0.5, height: 1)
    }

    private func show(_ image: Any?, on layer: CALayer, animated: Bool) {
        if animated, !layer.isHidden, (layer.contents as AnyObject?) !== (image as AnyObject?) {
            let fade = CABasicAnimation(keyPath: "contents")
            fade.fromValue = layer.contents ?? blankPaper
            fade.toValue = image ?? blankPaper
            fade.duration = 0.25
            layer.add(fade, forKey: "Honbako.Print")
        }
        layer.contents = image
    }

    private lazy var blankPaper: CGImage? = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let paper = leafPaper.map(UIColor.init(cgColor:)) ?? paper
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { context in
            paper.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }.cgImage
    }()

    nonisolated static let earlierPageLimit = HonbakoLastSpreadStore.earlierPageLimit

    static func earlierPageFaces(leafCount: Int, paired: Bool) -> [(front: Int?, back: Int?)] {
        (0..<leafCount).map { index in
            let fromLast = leafCount - 1 - index
            guard paired else { return (front: fromLast, back: nil) }
            let back = 2 * fromLast - 1
            return (front: back + 1, back: back >= 0 ? back : nil)
        }
    }

    static func printableLeaves(pages: Int, paired: Bool) -> Int {
        max(1, paired ? (pages + 1) / 2 : pages)
    }

    nonisolated static func laid(_ print: CGImage, on paper: UIColor) -> CGImage {
        switch print.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return print
        default: break
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        if print.bitsPerComponent <= 8 { format.preferredRange = .standard }
        let size = CGSize(width: print.width, height: print.height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            paper.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.interpolationQuality = .none
            UIImage(cgImage: print).draw(in: CGRect(origin: .zero, size: size))
        }.cgImage ?? print
    }

    nonisolated static func leafPrint(_ page: UIImage, aspect: CGFloat, paper: UIColor, height: CGFloat = 900) -> CGImage? {
        let upright = Self.upright(page)
        guard upright.size.width > 0, upright.size.height > 0, aspect > 0 else { return nil }
        let size = CGSize(width: max(1, (height * aspect).rounded()), height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            paper.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let scale = min(size.width / upright.size.width, size.height / upright.size.height)
            let fitted = CGSize(width: upright.size.width * scale, height: upright.size.height * scale)
            context.cgContext.interpolationQuality = .high
            upright.draw(in: CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2,
                                    width: fitted.width, height: fitted.height))
        }.cgImage
    }

    func follow(_ choreography: HonbakoBookOpeningChoreography) {
        let rebuilds = choreography.leafCount != leaves.count
        self.choreography = choreography
        if rebuilds {
            buildLeaves()
            if let spreadImage {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                spreadPrints.forEach { $0.contents = spreadImage }
                CATransaction.commit()
            }
        }
        if let drawn {
            let (pose, frame) = rendered(at: CGFloat(min(1, max(0, drawn.time / choreography.duration))), source: drawn.source)
            held = pose
            render(pose, frame: frame)
        }
    }

    #if DEBUG
    var debugPose: String {
        guard let held else { return "-" }
        let aspect = completedLeafFrame.map { $0.width / max(1, $0.height) } ?? 0
        let glass = book.presentation()?.bounds.height ?? book.bounds.height
        return String(format: "p%.1f r%.3f o%.3f l%.2f/%.2f a%.4f h%.0f/%.0f%@", held.pitch * 180 / .pi, held.rise, held.openness,
                      held.turns.first?.first ?? 0, held.turns.last?.first ?? 0, aspect, book.bounds.height, glass,
                      isPlaying ? String(format: " plays to %.3f", playsUntil) : "")
    }

    struct DebugGlass {
        var x: CGFloat, y: CGFloat, height: CGFloat, pitch: CGFloat, cover: CGFloat, leaf: CGFloat
        var alpha: Float, coverShown: Bool, coverState: String, perspective: CGFloat, leafShown: Bool
    }

    var debugPageRects: String {
        guard let window else { return "-" }
        func union(_ layers: [CALayer]) -> String {
            let shown = layers.filter { !$0.isHidden && $0.opacity > 0.01 && $0.contents != nil }
            guard !shown.isEmpty else { return "none" }
            let rect = shown.map { $0.convert($0.bounds, to: window.layer) }.reduce(CGRect.null) { $0.union($1) }
            return NSCoder.string(for: rect.integral)
        }
        return "unread " + union(unreadPage.map(\.layer)) + " read " + union(readPage.map(\.layer))
            + " spread " + union(spreadPrints) + String(format: " alpha %.2f", alpha)
    }

    var debugZero: CFTimeInterval?

    func debugExpected(at time: CFTimeInterval) -> (x: CGFloat, y: CGFloat, height: CGFloat)? {
        guard let zero = debugZero, let source = drawn?.source, choreography.duration > 0 else { return nil }
        let clock = CGFloat((time - zero) / choreography.duration)
        let (pose, frame) = rendered(at: min(1, max(0, clock)), source: source)
        let leaf = HonbakoBookMotion.stationaryLeaf(in: frame, paired: paired, rightToLeft: rightToLeft)
        return (HonbakoBookMotion.bindingX(in: leaf, rightToLeft: rightToLeft), leaf.midY - pose.float * leaf.height, leaf.height)
    }

    var debugPresentedBook: (x: CGFloat, y: CGFloat, height: CGFloat) {
        let b = book.presentation() ?? book
        return (b.position.x, b.position.y, b.bounds.height)
    }

    var debugGlass: DebugGlass {
        func turn(_ layer: CALayer?) -> CGFloat {
            guard let t = (layer?.presentation() ?? layer)?.transform else { return 0 }
            return atan2(-t.m13, t.m11) * 180 / .pi
        }
        let b = book.presentation() ?? book
        let pitch = atan2(b.transform.m23, b.transform.m22) * 180 / .pi
        let f = front.presentation() ?? front
        let h = hinge.presentation() ?? hinge
        let shown = !isHidden && !h.isHidden && (soft || !f.isHidden) && f.opacity > 0.01 && front.contents != nil
        let state = "\(front.contents == nil ? "nil" : "art")\(f.isHidden ? "/hidden" : "")\(h.isHidden ? "/hinge hidden" : "")"
            + (f.opacity < 0.99 ? String(format: "/op%.2f", f.opacity) : "")
        let firstLeaf = leaves.first?.first?.container
        let leafLayer = firstLeaf.flatMap { $0.presentation() ?? $0 }
        let leafShown = leafLayer.map { !$0.isHidden && $0.opacity > 0.01 } ?? false
        return DebugGlass(x: b.position.x, y: b.position.y, height: b.bounds.height, pitch: pitch,
                          cover: turn(hinge), leaf: turn(firstLeaf),
                          alpha: (layer.presentation() ?? layer).opacity * Float(alpha),
                          coverShown: shown, coverState: state,
                          perspective: -((layer.presentation() ?? layer).sublayerTransform.m34) * 1e6, leafShown: leafShown)
    }
    #endif

    var hasSpread: Bool { spreadImage != nil }

    var printedLeafFaces: [(front: Bool, back: Bool, backIsPlace: Bool)] {
        leaves.map { strips in
            let back = strips.first?.backPrint.contents
            return (strips.first?.frontPrint.contents != nil, back != nil,
                    back != nil && (back as AnyObject) === (spreadImage as AnyObject?))
        }
    }

    var facingPagePrints: [Any?] {
        (unreadPage + readPage).filter { !$0.layer.isHidden }.map { $0.layer.contents }
    }
    var softCover: (strips: Int, binding: CGFloat, edge: CGFloat)? {
        soft ? (coverStrips.count, held?.cover.first ?? 0, held?.cover.last ?? 0) : nil
    }

    var coverArt: Any? { front.contents }
    var spreadPrint: Any? { spreadImage }

    var leafFrontPrints: [Any?] { leaves.map { $0.first?.frontPrint.contents } }
    var leafGhosts: [(front: Bool, back: Bool)] {
        leaves.map { ($0.first?.frontGhost.contents != nil, $0.first?.backGhost.contents != nil) }
    }
    var leafBackPrints: [Any?] { leaves.map { $0.first?.backPrint.contents } }
    var leafBackCrops: [CGRect] { leaves.map { $0.first?.backPrint.contentsRect ?? .zero } }

    var blankFaces: [String] {
        guard let held, held.openness > 0 else { return [] }
        var blank: [String] = []
        if endpaper.backgroundColor == nil { blank.append("endpaper") }
        func printed(_ layer: CALayer) -> Bool { layer.contents != nil }
        let lastLifted = held.turns.last.map { ($0.first ?? 0) > 0 } ?? true
        if lastLifted, !unreadPage.allSatisfy({ printed($0.layer) }) { blank.append("unread page") }
        if readPage.contains(where: { !$0.layer.isHidden && !printed($0.layer) }) { blank.append("read page") }
        for (index, strips) in leaves.enumerated() {
            for (strip, layers) in strips.enumerated() where !layers.container.isHidden {
                let turn = held.turns[index][strip]
                if turn < 0.5, layers.frontPrinted, !printed(layers.frontPrint) { blank.append("leaf \(index) front"); break }
                if turn >= 0.5, layers.backPrinted, !printed(layers.backPrint) { blank.append("leaf \(index) back"); break }
            }
        }
        return blank
    }

    private static func distance(_ a: UIColor, _ b: UIColor) -> CGFloat {
        var red: CGFloat = 1, green: CGFloat = 1, blue: CGFloat = 1, alpha: CGFloat = 1
        var otherRed: CGFloat = 1, otherGreen: CGFloat = 1, otherBlue: CGFloat = 1
        guard a.getRed(&red, green: &green, blue: &blue, alpha: &alpha),
              b.getRed(&otherRed, green: &otherGreen, blue: &otherBlue, alpha: &alpha) else { return 0 }
        return max(abs(red - otherRed), abs(green - otherGreen), abs(blue - otherBlue))
    }

    private static func smoothEdges(_ layer: CALayer, outer: Bool) {
        layer.allowsEdgeAntialiasing = true
        layer.edgeAntialiasingMask = outer ? [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge]
                                           : [.layerBottomEdge, .layerTopEdge]
    }

    private static func sides(color: UIColor, texture: Bool, shade: Float, rim: Float, opacity: Float) -> Sides {
        let sides = Sides(shaped: texture)
        for layer in sides.all {
            let upright = layer === sides.fore
            layer.opacity = opacity
            layer.anchorPoint = upright ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
            layer.allowsEdgeAntialiasing = true
            layer.isHidden = true
            let dimness = layer === sides.tail ? shade : shade + 0.16
            if let shape = layer as? CAShapeLayer {
                shape.fillColor = pageEdgeColor
                shape.contentsScale = 3
                let dim = CAShapeLayer()
                dim.name = "shade"
                dim.fillColor = UIColor.black.cgColor
                dim.opacity = dimness
                let light = CAShapeLayer()
                light.name = "rim"
                light.fillColor = nil
                light.strokeColor = UIColor.white.cgColor
                light.lineWidth = 1.5
                light.opacity = rim
                let lines = CAShapeLayer()
                lines.name = "lines"
                lines.fillColor = nil
                lines.strokeColor = UIColor.black.cgColor
                lines.lineWidth = 0.6
                lines.opacity = 0.28
                lines.contentsScale = 3
                shape.addSublayer(dim)
                shape.addSublayer(lines)
                shape.addSublayer(light)
                continue
            }
            if texture { layer.contents = Self.pageEdges(vertical: upright) }
            layer.backgroundColor = color.cgColor
            layer.contentsGravity = .resize
            let dim = CALayer()
            dim.name = "shade"
            dim.backgroundColor = UIColor.black.cgColor
            dim.opacity = dimness
            layer.addSublayer(dim)
            let light = CALayer()
            light.name = "rim"
            light.backgroundColor = UIColor.white.cgColor
            light.opacity = rim
            layer.addSublayer(light)
        }
        return sides
    }

    private static let pageEdgeColor: CGColor = {
        let size = CGSize(width: 1.5, height: 1.5)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0, alpha: 0.1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: 0.5), blendMode: .normal)
        }
        return UIColor(patternImage: image).cgColor
    }()

    private static let edgeImages = NSCache<NSNumber, CGImage>()
    private static func pageEdges(vertical: Bool) -> CGImage? {
        let key = NSNumber(value: vertical)
        if let cached = edgeImages.object(forKey: key) { return cached }
        let length: CGFloat = 256
        let size = vertical ? CGSize(width: length, height: 8) : CGSize(width: 8, height: length)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for index in 0..<Int(length) {
                let along = CGFloat(index) / length
                let line: CGFloat = index.isMultiple(of: 3) ? 0.12 : 0
                let depth = 0.1 * along * along + 0.12 * max(0, 1 - along * 14)
                UIColor(white: 0, alpha: line + depth).setFill()
                context.fill(vertical ? CGRect(x: CGFloat(index), y: 0, width: 1, height: size.height)
                                      : CGRect(x: 0, y: CGFloat(index), width: size.width, height: 1), blendMode: .normal)
            }
        }.cgImage
        if let image { edgeImages.setObject(image, forKey: key) }
        return image
    }

    private static func pageStrip(image: CGImage?, paper: CGColor, towardRight: Bool, crop: CGRect, outer: Bool,
                                  pastBinding: Bool = false) -> (layer: CALayer, shade: Shade) {
        let layer = CALayer()
        let past: CGFloat = pastBinding ? 1 : 0
        var crop = crop
        crop.size.width *= 1 + past / stripSize.width
        if towardRight { crop.origin.x -= crop.width * past / (stripSize.width + past) }
        let width = stripSize.width + past
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: stripSize.height)
        layer.anchorPoint = CGPoint(x: (towardRight ? past : stripSize.width) / width, y: 0.5)
        layer.backgroundColor = image == nil ? paper : nil
        layer.contents = image
        layer.contentsRect = crop
        layer.contentsGravity = .resize
        layer.minificationFilter = .trilinear
        smoothEdges(layer, outer: outer)
        let shade = Shade(bounds: layer.bounds, bindingFirst: towardRight)
        smoothEdges(shade.layer, outer: outer)
        layer.addSublayer(shade.layer)
        return (layer, shade)
    }

    private func makeStrip(_ strip: Int, faces: (front: Int?, back: Int?), isLast: Bool, paper: CGColor) -> Strip {
        let container = CATransformLayer()
        container.bounds = CGRect(origin: .zero, size: Self.stripSize)
        container.anchorPoint = CGPoint(x: rightToLeft ? 1 : 0, y: 0.5)
        container.isHidden = true
        let outer = strip == Self.strips - 1
        let frontImage = faces.front.flatMap { $0 < earlierPages.count ? earlierPages[$0] : nil }
        let backImage = faces.back.flatMap { $0 < earlierPages.count ? earlierPages[$0] : nil }
        let landsAsFacingPage = isLast && paired
        let ghosts = ghostFaces(front: frontImage, back: backImage, landsAsFacingPage: landsAsFacingPage)
        let frontFace = face(image: frontImage, ghost: ghosts.front,
                             crop: Self.crop(strip: strip, onLeft: rightToLeft, paired: false), paper: paper, outer: outer,
                             foreEdge: outer ? (rightToLeft ? 0 : 1) : nil, bindingFirst: !rightToLeft)
        let backFace = face(image: landsAsFacingPage ? spreadImage : backImage, ghost: ghosts.back,
                            crop: Self.crop(strip: strip, onLeft: !rightToLeft, paired: landsAsFacingPage), paper: paper, outer: outer,
                            foreEdge: outer ? (rightToLeft ? 1 : 0) : nil, bindingFirst: rightToLeft)
        backFace.layer.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
        showPaper(frontFace.print.contents == nil, on: frontFace.layer, under: frontFace.ghost)
        showPaper(backFace.print.contents == nil, on: backFace.layer, under: backFace.ghost)
        if strip == 0 {
            for (face, bindingFirst) in [(frontFace, !rightToLeft), (backFace, rightToLeft)] {
                for layer in [face.layer, face.ghost, face.print, face.shade.layer] {
                    layer.edgeAntialiasingMask.insert(bindingFirst ? .layerLeftEdge : .layerRightEdge)
                }
            }
        }
        container.addSublayer(frontFace.layer)
        container.addSublayer(backFace.layer)
        if landsAsFacingPage { spreadPrints.append(backFace.print) }
        return Strip(container: container, frontPrint: frontFace.print, backPrint: backFace.print,
                     frontPrinted: frontImage != nil, backPrinted: landsAsFacingPage || backImage != nil,
                     frontShade: frontFace.shade, backShade: backFace.shade,
                     frontGhost: frontFace.ghost, backGhost: backFace.ghost,
                     frontPaper: frontFace.layer, backPaper: backFace.layer)
    }

    private func showPaper(_ shown: Bool, on sheet: CALayer, under ghost: CALayer) {
        sheet.backgroundColor = shown ? leafPaper ?? paper.cgColor : nil
        sheet.contents = shown ? paperStock : nil
        ghost.isHidden = !shown
    }

    private func ghostFaces(front: CGImage?, back: CGImage?, landsAsFacingPage: Bool) -> (front: CGImage?, back: CGImage?) {
        let whole = Self.wholePage
        let facingHalf = Self.facingHalf(rightToLeft: rightToLeft)
        let behindFront = landsAsFacingPage ? spreadImage.map { ($0, facingHalf) } : back.map { ($0, whole) }
        return (front: behindFront.flatMap { ghost(of: $0.0, crop: $0.1) },
                back: front.flatMap { ghost(of: $0, crop: whole) })
    }

    private func ghost(of image: CGImage, crop: CGRect) -> CGImage? {
        if let made = ghosts.first(where: { $0.source === image && $0.crop == crop }) { return made.ghost }
        let made = HonbakoPaperShowThrough.ghost(of: image, crop: crop)
        ghostsMadeHere += 1
        ghosts.append((image, crop, made))
        if ghosts.count > 24 { ghosts.removeFirst(ghosts.count - 24) }
        return made
    }

    private func updateGhosts() {
        let faces = Self.earlierPageFaces(leafCount: leaves.count, paired: paired)
        for (index, strips) in leaves.enumerated() {
            let front = faces[index].front.flatMap { $0 < earlierPages.count ? earlierPages[$0] : nil }
            let back = faces[index].back.flatMap { $0 < earlierPages.count ? earlierPages[$0] : nil }
            let ghosts = ghostFaces(front: front, back: back, landsAsFacingPage: index == leaves.count - 1 && paired)
            for strip in strips {
                if (strip.frontGhost.contents as AnyObject?) !== (ghosts.front as AnyObject?) { strip.frontGhost.contents = ghosts.front }
                if (strip.backGhost.contents as AnyObject?) !== (ghosts.back as AnyObject?) { strip.backGhost.contents = ghosts.back }
            }
        }
    }

    private static func paperStock(page: CGSize) -> CGImage? {
        guard page.width > 1, page.height > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(3, 900 / page.height)
        format.opaque = true
        return UIGraphicsImageRenderer(size: page, format: format).image { context in
            HonbakoPaperSurface.backgroundColor.setFill()
            context.fill(CGRect(origin: .zero, size: page))
        }.cgImage
    }

    private func face(image: CGImage?, ghost: CGImage?, crop: CGRect, paper: CGColor, outer: Bool, foreEdge: CGFloat?,
                      bindingFirst: Bool) -> (layer: CALayer, print: CALayer, shade: Shade, ghost: CALayer) {
        let bounds = CGRect(origin: .zero, size: Self.stripSize)
        let layer = CALayer()
        layer.frame = bounds
        layer.backgroundColor = paper
        layer.isDoubleSided = false
        let leafCrop = Self.leafCrop(of: crop)
        if let paperStock {
            layer.contents = paperStock
            layer.contentsRect = leafCrop
            layer.contentsGravity = .resize
        }
        let see = CALayer()
        see.frame = bounds
        see.contents = ghost
        see.contentsRect = leafCrop
        see.contentsGravity = .resize
        see.magnificationFilter = .linear
        layer.addSublayer(see)
        let print = CALayer()
        print.frame = bounds
        print.contents = image
        print.contentsRect = crop
        print.contentsGravity = .resize
        print.minificationFilter = .trilinear
        layer.addSublayer(print)
        let shade = Shade(bounds: bounds, bindingFirst: bindingFirst)
        layer.addSublayer(shade.layer)
        [layer, see, print, shade.layer].forEach { Self.smoothEdges($0, outer: outer) }
        if leafEdge > 0 {
            var lines = [CGRect(x: 0, y: 0, width: bounds.width, height: 3),
                         CGRect(x: 0, y: bounds.height - 3, width: bounds.width, height: 3)]
            if let foreEdge { lines.append(CGRect(x: foreEdge * (bounds.width - 2.5), y: 0, width: 2.5, height: bounds.height)) }
            for line in lines {
                let light = CALayer()
                light.frame = line
                light.backgroundColor = UIColor.white.cgColor
                light.opacity = leafEdge
                light.allowsEdgeAntialiasing = true
                layer.addSublayer(light)
            }
        }
        return (layer, print, shade, see)
    }

    private static func leafCrop(of crop: CGRect) -> CGRect {
        guard crop.width < 1 / CGFloat(strips) - 0.0001 else { return crop }
        let half: CGFloat = crop.minX >= 0.5 - 0.0001 ? 0.5 : 0
        return CGRect(x: (crop.minX - half) * 2, y: crop.minY, width: crop.width * 2, height: crop.height)
    }

    static func crop(strip: Int, onLeft: Bool, paired: Bool) -> CGRect {
        let count = CGFloat(strips)
        let start = onLeft ? 1 - CGFloat(strip + 1) / count : CGFloat(strip) / count
        guard paired else { return CGRect(x: start, y: 0, width: 1 / count, height: 1) }
        return CGRect(x: (onLeft ? 0 : 0.5) + start / 2, y: 0, width: 0.5 / count, height: 1)
    }

    func draw(clock: CGFloat, source: CGRect) -> Bool {
        guard bounds.width > 1, bounds.height > 1 else { return false }
        let clock = min(1, max(0, clock))
        let (rendered, frame) = rendered(at: clock, source: source)
        drawn = (Double(clock) * choreography.duration, source)
        held = rendered
        render(rendered, frame: frame)
        finishDraw(progress: clock, source: source, frame: frame, openness: rendered.openness, extent: 1)
        return true
    }

    private func rendered(at clock: CGFloat, source: CGRect) -> (Rendered, CGRect) {
        let pose = choreography.pose(at: clock)
        let frame = choreography.paperFrame(source: source, viewport: bounds, paired: paired,
                                            rightToLeft: rightToLeft, pose: pose)
        let turns = (0..<choreography.leafCount).map { leaf in
            (0..<Self.strips).map { strip in
                choreography.leafTurn(leaf, along: (CGFloat(strip) + 0.5) / CGFloat(Self.strips), at: clock)
            }
        }
        return (Rendered(openness: pose.openness, pitch: pose.pitch, rise: pose.rise, depth: pose.depth,
                         lift: pose.lift, readShare: pose.readShare, thickness: pose.thickness, float: pose.float,
                         turns: turns, cover: (0..<Self.strips).map { strip in
                             soft ? choreography.coverTurn(along: (CGFloat(strip) + 0.5) / CGFloat(Self.strips), at: clock) : pose.openness
                         }), frame)
    }

    struct Rehearsal {
        fileprivate var start: TimeInterval
        fileprivate let layers: [CALayer]
        fileprivate let keys: [[String]]
        fileprivate var tracks: [[[Any]]]
        fileprivate var taken: [[Bool]]
        fileprivate(set) var end: TimeInterval

        func delayed(by delay: TimeInterval) -> Rehearsal {
            var copy = self
            copy.start += delay
            copy.end += delay
            return copy
        }
    }
    private static let rehearsalStep: TimeInterval = 1.0 / 60
    private static let rehearsedKeys = ["transform", "position", "bounds", "opacity", "hidden", "zPosition"]
    private static let rehearsalKey = "Honbako.Rehearsed."
    private var playing: [CALayer] = []
    private var stretches = 0
    private var drawn: (time: TimeInterval, source: CGRect)?
    private(set) var playsUntil: TimeInterval = 0

    func rehearse(from start: TimeInterval, to end: TimeInterval, source: CGRect) -> Rehearsal? {
        guard bounds.width > 1, bounds.height > 1, end - start > Self.rehearsalStep * 2 else { return nil }
        #if DEBUG
        if let busy = HonbakoBookOpeningDebug.busy { Thread.sleep(forTimeInterval: busy) }
        #endif
        let count = min(300, Int(((end - start) / Self.rehearsalStep).rounded(.up)))
        var layers: [CALayer] = []
        func gather(_ layer: CALayer) {
            layers.append(layer)
            layer.sublayers?.forEach(gather)
        }
        layer.sublayers?.forEach(gather)
        layers.append(layer)
        let root = layer
        let coverPrints = Set(coverStrips.flatMap { [ObjectIdentifier($0.frontPrint), ObjectIdentifier($0.backPrint)] })
        let keys = layers.map { layer -> [String] in
            layer === root ? Self.rehearsedKeys + ["sublayerTransform"] : layer is CAShapeLayer ? Self.rehearsedKeys + ["path"]
                : layer is CAGradientLayer ? Self.rehearsedKeys + ["colors"]
                : coverPrints.contains(ObjectIdentifier(layer)) ? Self.rehearsedKeys + ["contentsRect"] : Self.rehearsedKeys
        }
        let before = (held: held, frame: completedPaperFrame, pitch: completedPitch)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        func show(_ sample: Int) {
            let clock = CGFloat(min(1, max(0, (start + Double(sample) * Self.rehearsalStep) / choreography.duration)))
            let (pose, frame) = rendered(at: clock, source: source)
            render(pose, frame: frame)
        }
        let hiddenSlot = Self.rehearsedKeys.firstIndex(of: "hidden") ?? 0
        var first: [[Any]] = []
        let taken = zip(layers, keys).map { layer, keys -> [Bool] in
            let playing = layer.animationKeys()?.filter { $0.hasPrefix(Self.rehearsalKey) } ?? []
            return keys.map { key in playing.contains { $0.hasSuffix("." + key) } }
        }
        var moves = taken
        for index in moves.indices { moves[index][hiddenSlot] = true }
        for sample in Array(Swift.stride(from: 0, to: count, by: 6)) + [count] {
            show(sample)
            for (index, layer) in layers.enumerated() {
                if sample == 0 {
                    first.append(keys[index].map { layer.value(forKey: $0) ?? NSNull() })
                } else {
                    for (slot, key) in keys[index].enumerated() where !moves[index][slot] {
                        let value = layer.value(forKey: key) ?? NSNull()
                        if !CFEqual(value as CFTypeRef, first[index][slot] as CFTypeRef) { moves[index][slot] = true }
                    }
                }
            }
        }
        var tracks = keys.map { $0.map { _ in [Any]() } }
        for sample in 0...count {
            show(sample)
            for (index, layer) in layers.enumerated() {
                for (slot, key) in keys[index].enumerated() where moves[index][slot] {
                    tracks[index][slot].append(layer.value(forKey: key) ?? NSNull())
                }
            }
        }
        if let pose = before.held, let frame = before.frame { render(pose, frame: frame) }
        completedPitch = before.pitch
        return Rehearsal(start: start, layers: layers, keys: keys, tracks: tracks, taken: taken,
                         end: start + Double(count) * Self.rehearsalStep)
    }

    func play(_ rehearsal: Rehearsal, zero: CFTimeInterval, after: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !after { stopPlaying() } else { dropStretches(from: zero + rehearsal.start) }
        stretches += 1
        var given: [String: Int] = [:]
        let hiddenSlot = Self.rehearsedKeys.firstIndex(of: "hidden") ?? 0
        for (index, layer) in rehearsal.layers.enumerated() {
            if layer.isHidden, !rehearsal.taken[index][hiddenSlot],
               rehearsal.tracks[index][hiddenSlot].allSatisfy({ ($0 as? NSNumber)?.boolValue == true }) { continue }
            for (slot, key) in rehearsal.keys[index].enumerated() {
                let values = rehearsal.tracks[index][slot]
                guard let first = values.first, !(first is NSNull), values.count > 1,
                      rehearsal.taken[index][slot] || values.contains(where: { !CFEqual($0 as CFTypeRef, first as CFTypeRef) }),
                      !values.contains(where: { $0 is NSNull }) else { continue }
                let animation = CAKeyframeAnimation(keyPath: key)
                animation.values = values
                if key == "hidden" {
                    animation.calculationMode = .discrete
                    animation.duration = Double(values.count) * Self.rehearsalStep
                } else {
                    animation.calculationMode = .linear
                    animation.duration = Double(values.count - 1) * Self.rehearsalStep
                }
                animation.beginTime = layer.convertTime(zero + rehearsal.start, from: nil)
                animation.fillMode = after ? .forwards : .both
                animation.isRemovedOnCompletion = false
                layer.add(animation, forKey: Self.rehearsalKey + "\(stretches)." + key)
                given[key, default: 0] += 1
            }
            playing.append(layer)
        }
        playsUntil = rehearsal.end
        CATransaction.commit()
        #if DEBUG
        debugZero = zero
        HonbakoBookOpeningFrameLog.shared.mark("plays " + given.sorted { $0.key < $1.key }
            .map { "\($0.key) \($0.value)" }.joined(separator: ", ") + " of \(rehearsal.layers.count) layers")
        #endif
    }

    private func dropStretches(from moment: CFTimeInterval) {
        var dropped = 0
        for layer in playing {
            let begins = layer.convertTime(moment, from: nil)
            for key in layer.animationKeys() ?? [] where key.hasPrefix(Self.rehearsalKey) {
                guard let animation = layer.animation(forKey: key), animation.beginTime >= begins - 0.0001 else { continue }
                layer.removeAnimation(forKey: key)
                dropped += 1
            }
        }
        #if DEBUG
        if dropped > 0 { HonbakoBookOpeningFrameLog.shared.mark("dropped \(dropped) stretches still to come") }
        #endif
    }

    func stopPlaying() {
        guard !playing.isEmpty else { return }
        for layer in playing {
            for key in layer.animationKeys() ?? [] where key.hasPrefix(Self.rehearsalKey) {
                layer.removeAnimation(forKey: key)
            }
        }
        playing = []
        playsUntil = 0
    }

    var isPlaying: Bool { !playing.isEmpty }
    var holdsReaderPrint = false
    var readerPrint: UIImage?

    @discardableResult
    func goOn(_ next: HonbakoBookOpeningChoreography, from: TimeInterval, zero: CFTimeInterval, after: Bool,
              takesOver: Bool = false, source: CGRect) -> HonbakoBookOpeningChoreography {
        let end = next.hold < HonbakoBookOpeningChoreography.untilLoaded ? next.duration + 1.0 / 60 : next.foreseen
        #if DEBUG
        let drawn = HonbakoBookOpeningFrameLog.shared.measure("rest") {
            rehearse(from: from, to: end, source: source)
        }
        #else
        let drawn = rehearse(from: from, to: end, source: source)
        #endif
        guard var rest = drawn else { stopPlaying(); return next }
        var followed = next
        let late = CACurrentMediaTime() - zero - from
        let playsOn = takesOver && next.pose(atTime: from + max(0, late)).openness <= 0
        if !playsOn, let later = Self.delay(next, overrun: late, from: from, after: after) {
            followed = later
            rest = rest.delayed(by: later.wait - next.wait)
            follow(later)
            #if DEBUG
            HonbakoBookOpeningFrameLog.shared.mark(String(format: "stays shut %.0f ms more", (later.wait - next.wait) * 1000))
            #endif
        }
        play(rest, zero: zero, after: after)
        return followed
    }

    static func delay(_ next: HonbakoBookOpeningChoreography, overrun: TimeInterval, from: TimeInterval,
                      after: Bool) -> HonbakoBookOpeningChoreography? {
        guard !after, overrun > 1.0 / 120, next.pose(atTime: from).openness <= 0 else { return nil }
        if !next.leavesWait, next.hold >= HonbakoBookOpeningChoreography.untilLoaded {
            return next.stayingShut(for: next.printWait + overrun)
        }
        guard next.leavesWait, next.hold > 0,
              next.hold < HonbakoBookOpeningChoreography.untilLoaded else { return nil }
        return next.arriving(at: next.deadline + next.hold + overrun)
    }

    func agreement(with next: HonbakoBookOpeningChoreography, from time: TimeInterval) -> TimeInterval {
        guard isPlaying, next.leafCount == leaves.count else { return time }
        var moment = time
        while moment < playsUntil {
            guard choreography.agrees(with: next, atTime: moment) else { return moment }
            moment += Self.rehearsalStep
        }
        return playsUntil
    }

    func draw(progress: CGFloat, source: CGRect, paperFrame: CGRect?, deltaTime _: TimeInterval) -> Bool {
        guard bounds.width > 1, bounds.height > 1 else { return false }
        stopPlaying()
        let remaining = min(1, max(0, progress))
        let pose: Rendered
        if let held {
            pose = held.scaled(by: remaining)
        } else {
            pose = Rendered(openness: remaining, pitch: 0, rise: remaining, depth: 0, lift: 0, readShare: 0,
                            thickness: choreography.thickness,
                            turns: Array(repeating: Array(repeating: 0, count: Self.strips), count: choreography.leafCount),
                            cover: Array(repeating: remaining, count: Self.strips))
        }
        let frame = paperFrame ?? HonbakoBookMotion.paperFrame(source: source, destination: bounds, paired: paired,
                                                              rightToLeft: rightToLeft, progress: remaining)
        render(pose, frame: frame)
        finishDraw(progress: remaining, source: source, frame: frame, openness: pose.openness, extent: remaining)
        return true
    }

    private func finishDraw(progress: CGFloat, source: CGRect, frame: CGRect, openness: CGFloat, extent: CGFloat) {
        let leaf = HonbakoBookMotion.stationaryLeaf(in: frame, paired: paired, rightToLeft: rightToLeft)
        visibleBookFrame = HonbakoBookMotion.visiblePaper(in: leaf, rightToLeft: rightToLeft, progress: openness)
        completedFrames += 1
        completedProgress = progress
        completedSourceFrame = source
        completedOpenness = extent
        completedPaperFrame = frame
        let percent = Int(progress * 100)
        if lastAccessibilityPercent != percent {
            lastAccessibilityPercent = percent
            accessibilityValue = "\(percent) percent"
        }
    }

    private func render(_ pose: Rendered, frame: CGRect) {
        completedPitch = pose.pitch
        let leaf = HonbakoBookMotion.stationaryLeaf(in: frame, paired: paired, rightToLeft: rightToLeft)
        let width = leaf.width, height = leaf.height
        let side: CGFloat = rightToLeft ? -1 : 1
        let count = leaves.count

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var perspective = CATransform3DIdentity
        let grown = min(1, max(0, (frame.height / max(1, bounds.height) - 0.62) / 0.38))
        let allLanded = count > 0 && (pose.turns.last?.allSatisfy { $0 >= 1 } ?? false)
        perspective.m34 = -((allLanded ? 0 : 0.04) + 0.96 * (1 - grown) * (1 - grown)) / max(620, bounds.height * Self.eyeDistance)
        layer.sublayerTransform = perspective

        let space = CGRect(x: -width, y: 0, width: width * 2, height: height)
        book.bounds = space
        book.position = CGPoint(x: HonbakoBookMotion.bindingX(in: leaf, rightToLeft: rightToLeft),
                                y: leaf.midY - pose.float * height)
        book.transform = CATransform3DMakeRotation(pose.pitch, 1, 0, 0)

        let body = height * pose.thickness * pose.depth
        let wear = Self.cover(thickness: pose.thickness, soft: soft)
        let board = height * wear.board * pose.depth
        let lip = height * wear.lip * pose.depth
        let readDepth = body * pose.readShare
        let unreadDepth = body - readDepth
        let floor = -body
        let unreadTop = -readDepth
        let readTop = floor + readDepth
        let under = floor - Self.clearance * pose.openness * (1 - pose.lift)
        let stripWidth = width / CGFloat(Self.strips)
        let unit = width / 8
        let knit = HonbakoBookOpeningChoreography.smooth(Double((pose.openness - 0.25) / 0.75))
        let arch = min(body * 0.4, unit)
        let binding = floor + arch
        let unreadDip = min(unreadTop - binding, unit * 2.2) * knit
        let readDip = min(readTop - binding, unit * 2.2) * knit
        let unreadBevel = unreadDepth * Self.fan * knit
        let readBevel = readDepth * Self.fan * knit

        let crease = 0.3 * HonbakoBookOpeningChoreography.smooth(Double(min(1, pose.depth * 1.6)))
        func hollow(_ dip: CGFloat) -> CGFloat { knit * (crease + (1 - 0.3) * min(1, max(0, dip) / max(0.01, unit * 0.8))) }
        lay(unreadPage, toward: side, stripWidth: stripWidth, height: height, plane: unreadTop, dip: unreadDip,
            shade: hollow(unreadDip))
        place(unreadBlock, from: 0, to: side * width, top: 0, bottom: height, upper: unreadTop, thickness: unreadDepth,
              dip: unreadDip, bevel: unreadBevel)
        let coverIsDown = !soft || (pose.cover.last ?? 1) > 0.985
        place(readBlock, from: 0, to: -side * width, top: 0, bottom: height, upper: readTop, thickness: coverIsDown ? readDepth : 0,
              dip: max(0, readDip), bevel: readBevel)
        backBoard.isHidden = board < 0.25
        if !backBoard.isHidden {
            let reach = width + lip + unreadBevel
            backBoard.frame = CGRect(x: side > 0 ? 0 : -reach, y: -lip, width: reach, height: height + lip * 2)
            backBoard.zPosition = under - 0.05
        }
        place(backBoardEdges, from: 0, to: side * (width + lip + unreadBevel), top: -lip, bottom: height + lip, upper: under - 0.05,
              thickness: board)

        let gap = Self.restingGap + (Self.stackGap - Self.restingGap) * pose.lift
        let cover = CGSize(width: width + lip, height: height + lip * 2)
        hinge.bounds = CGRect(origin: .zero, size: cover)
        hinge.position = CGPoint(x: 0, y: height / 2)
        hinge.transform = CATransform3DConcat(CATransform3DConcat(
            CATransform3DMakeTranslation(0, 0, gap * CGFloat(count + 1) * (1 - pose.openness) + body / 2),
            CATransform3DMakeRotation(-side * .pi * pose.openness, 0, 1, 0)), CATransform3DMakeTranslation(-side * readBevel, 0, under - floor - body / 2))
        front.frame = hinge.bounds
        front.zPosition = board + 0.01
        back.bounds = hinge.bounds
        back.position = CGPoint(x: cover.width / 2, y: cover.height / 2)
        back.zPosition = -0.01
        back.borderWidth = lip * 0.8
        backShade.frame = back.bounds
        endpaper.frame = back.bounds.insetBy(dx: lip * 0.8, dy: lip * 0.8)
        let ghost = HonbakoPaperShowThrough.coverGhostFrame(in: back.bounds, coverAspect: coverAspect,
                                                            rightToLeft: rightToLeft)
        let shown = ghost.intersection(back.bounds)
        endpaperGhost.frame = shown.isNull ? .zero : shown.offsetBy(dx: -lip * 0.8, dy: -lip * 0.8)
        endpaperGhost.contentsRect = shown.isNull || ghost.width < 1 ? CGRect(x: 0, y: 0, width: 1, height: 1)
            : CGRect(x: (shown.minX - ghost.minX) / ghost.width, y: 0, width: shown.width / ghost.width, height: 1)
        backShade.opacity = Float(0.3 * (1 - pose.openness))
        let free = rightToLeft ? 0 : cover.width
        let bound = rightToLeft ? cover.width : 0
        if soft {
            let shut = gap * CGFloat(count + 1)
            layCover(pose.cover, from: CGPoint(x: 0, y: shut + (under - shut) * knit),
                     side: side, width: cover.width, height: cover.height, openness: pose.openness)
        } else {
            place(frontBoardEdges, from: bound, to: free, top: 0, bottom: cover.height, upper: board, thickness: board)
        }
        let spineDepth = body + board * 2
        spine.isHidden = soft || spineDepth < 0.5 || pose.openness > 0.5
        if !spine.isHidden {
            spine.bounds = CGRect(x: 0, y: 0, width: spineDepth, height: cover.height)
            spine.position = CGPoint(x: bound, y: cover.height / 2)
            spine.transform = CATransform3DConcat(CATransform3DMakeRotation(.pi / 2, 0, 1, 0),
                                                  CATransform3DMakeTranslation(0, 0, board))
            spine.sublayers?.first?.frame = spine.bounds
        }

        let capTop = board * max(0, 1 - pose.openness * 2)
        for (cap, y) in zip(spineCaps, [height + lip, -lip]) {
            cap.isHidden = spine.isHidden
            guard !cap.isHidden else { continue }
            cap.opacity = Float(1 - HonbakoBookOpeningChoreography.smooth(Double(pose.openness) / 0.5))
            cap.bounds = CGRect(x: 0, y: 0, width: board + lip * 0.6, height: capTop - floor + board)
            cap.position = CGPoint(x: side * (lip * 0.6 - board) / 2, y: y)
            cap.transform = CATransform3DConcat(CATransform3DMakeRotation(-.pi / 2, 1, 0, 0),
                                                CATransform3DMakeTranslation(0, 0, capTop))
            cap.sublayers?.first?.frame = cap.bounds
        }

        openSpine.isHidden = soft || board < 0.25 || pose.openness < 0.3
        if !openSpine.isHidden {
            openSpine.opacity = Float(HonbakoBookOpeningChoreography.smooth(Double(pose.openness - 0.3) / 0.12))
            let far = lip * 1.5 + max(readBevel, (body / 2 + board) * sin(.pi * min(1, pose.openness)))
            openSpine.frame = CGRect(x: side > 0 ? -far : -lip * 1.5, y: -lip, width: far + lip * 1.5, height: height + lip * 2)
            openSpine.zPosition = under + 0.04
        }
        let archHeight = (binding - floor) * knit
        spineArch.isHidden = archHeight < 1
        if !spineArch.isHidden {
            let half = archHeight * 1.7
            spineArch.bounds = CGRect(x: 0, y: 0, width: half * 2, height: archHeight)
            spineArch.position = CGPoint(x: 0, y: height + 0.6)
            spineArch.transform = CATransform3DConcat(CATransform3DMakeRotation(-.pi / 2, 1, 0, 0),
                                                      CATransform3DMakeTranslation(0, 0, floor + archHeight))
            let curve = CGMutablePath()
            curve.move(to: CGPoint(x: 0, y: archHeight))
            curve.addCurve(to: CGPoint(x: half, y: 0), control1: CGPoint(x: half * 0.35, y: archHeight * 0.7),
                           control2: CGPoint(x: half * 0.55, y: 0))
            curve.addCurve(to: CGPoint(x: half * 2, y: archHeight), control1: CGPoint(x: half * 1.45, y: 0),
                           control2: CGPoint(x: half * 1.65, y: archHeight * 0.7))
            for case let band as CAShapeLayer in spineArch.sublayers ?? [] {
                band.frame = spineArch.bounds
                band.path = curve
            }
            spineArch.path = curve
        }

        for (index, strips) in leaves.enumerated() {
            let turns = pose.turns[index]
            let landed = turns.allSatisfy { $0 >= 1 }
            let covered = index > 0 && (pose.turns[index - 1].first ?? 0) <= 0
            let buried = landed && (index + 1 < count ? pose.turns[index + 1].allSatisfy { $0 >= 1 } : false)
            let mean = turns.reduce(0, +) / CGFloat(max(1, turns.count))
            let hidden = covered || buried || (allLanded && paired) || pose.openness <= 0
            let resting = unreadTop + gap * CGFloat(count - index)
            let lying = readTop + gap * CGFloat(index + 1)
            let dip = unreadDip + (readDip - unreadDip) * mean
            var points = [CGPoint(x: 0, y: resting + (lying - resting) * mean)]
            for turn in turns {
                let last = points[points.count - 1]
                points.append(CGPoint(x: last.x + side * stripWidth * cos(.pi * turn), y: last.y + stripWidth * sin(.pi * turn)))
            }
            for edge in points.indices { points[edge].y -= dip * Self.gutterFall(Self.along(edge)) }
            let deep = hollow(dip) * 0.6
            var lean: [CGFloat] = [], curl: [CGFloat] = []
            var before = CGFloat.pi * (turns.first ?? 0)
            for turn in turns {
                lean.append(abs(sin(.pi * turn)))
                curl.append(min(1, abs(before - .pi * turn) * 0.275 * CGFloat(Self.strips)))
                before = .pi * turn
            }
            func atEdge(_ values: [CGFloat], _ edge: Int) -> CGFloat {
                guard !values.isEmpty else { return 0 }
                return (values[max(0, edge - 1)] + values[min(values.count - 1, edge)]) / 2
            }
            func shade(_ edge: Int, lean leanWeight: CGFloat, curl curlWeight: CGFloat) -> CGFloat {
                leanWeight * atEdge(lean, edge) + curlWeight * atEdge(curl, edge)
                    + Self.gutterShade(Self.along(edge)) * deep
            }
            let next = index + 1 < count ? pose.turns[index + 1] : nil
            for (strip, layers) in strips.enumerated() {
                let underNext = turns[strip] >= 1 && (next.map { $0[strip] >= 1 } ?? false)
                let stripHidden = hidden || underNext, wasShown = !layers.container.isHidden
                layers.container.isHidden = stripHidden
                if !stripHidden || wasShown {
                    let from = points[strip], to = points[strip + 1]
                    let slope = atan2(to.y - from.y, side * (to.x - from.x))
                    layers.container.position = CGPoint(x: 0, y: height / 2)
                    layers.container.transform = CATransform3DConcat(CATransform3DConcat(
                        CATransform3DMakeScale((hypot(to.x - from.x, to.y - from.y) + 0.7) / Self.stripSize.width,
                                               height / Self.stripSize.height, 1),
                        CATransform3DMakeRotation(-side * slope, 0, 1, 0)), CATransform3DMakeTranslation(from.x, 0, from.y))
                    layers.frontShade.set(binding: shade(strip, lean: 0.3, curl: 0.16),
                                          outer: shade(strip + 1, lean: 0.3, curl: 0.16))
                    layers.backShade.set(binding: shade(strip, lean: 0.2, curl: 0.22),
                                         outer: shade(strip + 1, lean: 0.2, curl: 0.22))
                }
            }
        }
        let wholeRead = allLanded && paired
        readPage.forEach { $0.layer.isHidden = !wholeRead }
        if wholeRead {
            lay(readPage, toward: -side, stripWidth: stripWidth, height: height, plane: readTop + gap * CGFloat(count + 2),
                dip: readDip, shade: hollow(readDip))
        }

        landing.isHidden = !allLanded || grown < 0.7
        if !landing.isHidden {
            landing.bounds = CGRect(x: 0, y: 0, width: paired ? width * 2 : width, height: height)
            landing.position = CGPoint(x: paired ? 0 : side * width / 2, y: height / 2)
            landing.zPosition = max(readTop, unreadTop) + gap * CGFloat(count + 2) + Self.clearance
        }

        let lying = min(1, sin(pose.pitch) / sin(HonbakoBookOpeningChoreography.shutPitch))
        let reach = width * (1 + pose.openness) * (1.08 + 0.22 * pose.rise)
        let shadowHeight = max(1, height * (0.13 + 0.1 * pose.rise))
        let tail = leaf.midY + height / 2 * cos(pose.pitch) + (body + board * 2) * sin(pose.pitch)
        contactShadow.bounds = CGRect(x: 0, y: 0, width: reach, height: shadowHeight)
        contactShadow.position = CGPoint(x: book.position.x + side * width / 2 * (1 - pose.openness),
                                         y: tail + shadowHeight * 0.1 + height * 0.07 * pose.rise * lying)
        contactShadow.opacity = Float(min(1, pose.depth * lying) * (0.95 - 0.4 * pose.rise))
        CATransaction.commit()
    }

    private func lay(_ page: [(layer: CALayer, shade: Shade)], toward direction: CGFloat, stripWidth: CGFloat,
                     height: CGFloat, plane: CGFloat, dip: CGFloat, shade: CGFloat) {
        func fall(_ edge: Int) -> CGFloat { dip * Self.gutterFall(Self.along(edge)) }
        for (strip, part) in page.enumerated() {
            let from = plane - fall(strip), to = plane - fall(strip + 1)
            part.layer.position = CGPoint(x: 0, y: height / 2)
            part.layer.transform = CATransform3DConcat(CATransform3DConcat(
                CATransform3DMakeScale((hypot(stripWidth, to - from) + 0.7) / Self.stripSize.width,
                                       height / Self.stripSize.height, 1),
                CATransform3DMakeRotation(-direction * atan2(to - from, stripWidth), 0, 1, 0)),
                CATransform3DMakeTranslation(direction * stripWidth * CGFloat(strip), 0, from))
            func dark(_ edge: Int) -> CGFloat { Self.gutterShade(Self.along(edge)) * shade }
            part.shade.set(binding: dark(strip), outer: dark(strip + 1))
        }
    }

    private func place(_ sides: Sides, from: CGFloat, to: CGFloat, top: CGFloat, bottom: CGFloat, upper: CGFloat,
                       thickness: CGFloat, dip: CGFloat = 0, bevel: CGFloat = 0) {
        let hidden = thickness < 0.25
        for layer in sides.all { layer.isHidden = hidden }
        guard !hidden else { return }
        let direction: CGFloat = to >= from ? 1 : -1
        let span = abs(to - from), width = span + bevel
        let down = CATransform3DConcat(CATransform3DMakeRotation(-.pi / 2, 1, 0, 0), CATransform3DMakeTranslation(0, 0, upper))
        for (layer, y) in [(sides.tail, bottom), (sides.head, top)] {
            layer.bounds = CGRect(x: 0, y: 0, width: width, height: thickness)
            layer.position = CGPoint(x: from + direction * width / 2, y: y)
            layer.transform = down
            guard let shape = layer as? CAShapeLayer else { continue }
            let cut = [width, thickness, dip, bevel, direction]
            if let last = shape.value(forKey: "honbakoCut") as? [CGFloat], last.count == cut.count,
               zip(last, cut).allSatisfy({ abs($0 - $1) < 0.02 }) { continue }
            shape.setValue(cut, forKey: "honbakoCut")
            func along(_ distance: CGFloat) -> CGFloat { direction > 0 ? distance : width - distance }
            let path = CGMutablePath()
            path.move(to: CGPoint(x: along(0), y: thickness))
            let steps = 14
            for step in 0...steps {
                let out = Self.gutterReach * CGFloat(step) / CGFloat(steps)
                path.addLine(to: CGPoint(x: along(span * out), y: min(thickness, dip * Self.gutterFall(out))))
            }
            path.addLine(to: CGPoint(x: along(span), y: 0))
            let top = path.copy()
            path.addLine(to: CGPoint(x: along(width), y: thickness))
            path.closeSubpath()
            shape.path = path
            let lines = CGMutablePath()
            let count = min(14, Int(thickness / 2.2))
            for line in 0..<max(0, count - 1) {
                let depth = CGFloat(line + 1) / CGFloat(count)
                for step in 0...steps {
                    let out = Self.gutterReach * CGFloat(step) / CGFloat(steps)
                    let point = CGPoint(x: along(span * out), y: depth * thickness + (1 - depth) * dip * Self.gutterFall(out))
                    if step == 0 { lines.move(to: point) } else { lines.addLine(to: point) }
                }
                lines.addLine(to: CGPoint(x: along(span + bevel * depth), y: depth * thickness))
            }
            for case let part as CAShapeLayer in shape.sublayers ?? [] {
                part.frame = shape.bounds
                part.path = part.name == "rim" ? top : part.name == "lines" ? lines : path
            }
        }
        sides.fore.bounds = CGRect(x: 0, y: 0, width: hypot(thickness, bevel), height: bottom - top)
        sides.fore.position = CGPoint(x: to, y: (top + bottom) / 2)
        sides.fore.transform = CATransform3DConcat(
            CATransform3DMakeRotation(.pi / 2 - direction * atan2(bevel, thickness), 0, 1, 0),
            CATransform3DMakeTranslation(0, 0, upper))
        for layer in sides.all where !(layer is CAShapeLayer) {
            for sublayer in layer.sublayers ?? [] {
                if sublayer.name == "rim" {
                    sublayer.frame = layer === sides.fore
                        ? CGRect(x: 0, y: 0, width: min(1.5, thickness), height: layer.bounds.height)
                        : CGRect(x: 0, y: 0, width: layer.bounds.width, height: min(1.5, thickness))
                } else {
                    sublayer.frame = layer.bounds
                }
            }
        }
    }

    func containsBook(at point: CGPoint) -> Bool { visibleBookFrame.contains(point) }

    private static func isDark(_ paper: UIColor) -> Bool {
        var white: CGFloat = 1, alpha: CGFloat = 1
        return paper.getWhite(&white, alpha: &alpha) && white < 0.4
    }

    private static func boardColor(of cover: CGImage?) -> UIColor {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let cover, let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return UIColor(white: 0.22, alpha: 1)
        }
        context.interpolationQuality = .low
        context.draw(cover, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        func channel(_ value: UInt8) -> CGFloat { CGFloat(value) / 255 * 0.62 }
        return UIColor(red: channel(pixel[0]), green: channel(pixel[1]), blue: channel(pixel[2]), alpha: 1)
    }

    private static func deepened(_ board: UIColor) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        guard board.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return board }
        return UIColor(red: red * 0.45, green: green * 0.45, blue: blue * 0.45, alpha: 1)
    }

    private static func lifted(_ paper: UIColor) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        guard paper.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return paper }
        return UIColor(red: red + (1 - red) * 0.12, green: green + (1 - green) * 0.12, blue: blue + (1 - blue) * 0.12, alpha: 1)
    }

    private static func lining(_ board: UIColor, paper: UIColor) -> UIColor {
        var red: CGFloat = 1, green: CGFloat = 1, blue: CGFloat = 1, alpha: CGFloat = 1
        var boardRed: CGFloat = 0, boardGreen: CGFloat = 0, boardBlue: CGFloat = 0
        if !paper.getRed(&red, green: &green, blue: &blue, alpha: &alpha) { (red, green, blue) = (1, 1, 1) }
        guard board.getRed(&boardRed, green: &boardGreen, blue: &boardBlue, alpha: &alpha) else { return paper }
        let dark = isDark(paper)
        func mix(_ paper: CGFloat, _ board: CGFloat) -> CGFloat {
            dark ? paper * 0.8 + board * 0.08 + 0.1 : paper * 0.84 + board * 0.06 + 0.06
        }
        return UIColor(red: mix(red, boardRed), green: mix(green, boardGreen), blue: mix(blue, boardBlue), alpha: 1)
    }

    private nonisolated static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
