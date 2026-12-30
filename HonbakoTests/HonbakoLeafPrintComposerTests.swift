import Testing
import UIKit
@testable import Honbako

@MainActor
@Suite(.serialized)
struct HonbakoLeafPrintComposerTests {
    private let leafSize = CGSize(width: 300, height: 440)

    @Test("A page leaf's composed print matches its rendered print", arguments: ["light", "dark"])
    func normalPage(style: String) async throws {
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let leaf = ReaderPageViewController(type: .page, host: nil, temporaryPageStore: store)
        leaf.overrideUserInterfaceStyle = style == "dark" ? .dark : .light
        let host = try host(leaf)
        defer { host.close() }
        leaf.pageView?.setPageImage(Self.pageArt(size: CGSize(width: 600, height: 860)))
        try await settle(leaf.view)
        try await expectMatch(leaf.view, edge: .none)
    }

    @Test("A spread's leaves print with their binding light and curved shoulder", arguments: [0, 1])
    func spreadLeaf(index: Int) async throws {
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let leaves = [ReaderPageViewController(type: .page, host: nil, temporaryPageStore: store),
                      ReaderPageViewController(type: .page, host: nil, temporaryPageStore: store)]
        let spread = ReaderBookSpreadViewController(leaves: leaves)
        let host = try host(spread, size: CGSize(width: leafSize.width * 2, height: leafSize.height))
        defer { host.close() }
        for leaf in leaves { leaf.pageView?.setPageImage(Self.pageArt(size: CGSize(width: 600, height: 900))) }
        try await settle(spread.view)
        let leaf = leaves[index]
        #expect(leaf.view.layer.sublayers?.contains { $0.name == ReaderBookSpineView.bindingLightingName } == true)
        leaf.willMove(toParent: nil)
        leaf.view.removeFromSuperview()
        leaf.removeFromParent()
        let alone = try self.host(leaf)
        defer { alone.close() }
        try await expectMatch(leaf.view, edge: index == 0 ? .right : .left)
    }

    @Test("A blank leaf prints its see-through of the page on its other side")
    func blankWithShowThrough() async throws {
        let leaf = ReaderPageViewController(type: .blank, host: nil)
        let far = Self.pageArt(size: CGSize(width: 600, height: 860))
        leaf.showThroughSource = { (far, CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let host = try host(leaf)
        defer { host.close() }
        leaf.refreshShowThrough(animated: false)
        try await settle(leaf.view)
        try await expectMatch(leaf.view, edge: .left)
    }

    @Test("Each half of a wide page prints its own half", arguments: ["left", "right"])
    func wideHalf(side: String) async throws {
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let canonical = ReaderPageViewController(type: .page, host: nil, temporaryPageStore: store)
        canonical.loadViewIfNeeded()
        canonical.pageView?.setPageImage(Self.pageArt(size: CGSize(width: 1200, height: 860)))
        let leaf = ReaderBookWideLeafViewController(canonicalController: canonical, side: side == "left" ? .left : .right)
        let host = try host(leaf)
        defer { host.close() }
        leaf.refreshImage()
        try await settle(leaf.view)
        try await expectMatch(leaf.view, edge: side == "left" ? .right : .left)
    }

    @Test("A page of a text book prints away from the main thread as it is shown, and passed as it is read",
          arguments: ["left", "right", "alone"], ["light", "dark"])
    func bookPage(place: String, style: String) async throws {
        let place: TextLeafViewController.Place = place == "left" ? .left : place == "right" ? .right : .alone
        let words = """
        # A heading

        Some *leaning* and **heavy** words, with [a link](https://example.com) and `a machine`, that go on for a few lines.

        > Words of somebody else, set further in than the others are.

        1. One thing
        2. And another

        星を待つ駅で、誰かが本を読んでいる。
        """
        let traits = UITraitCollection(userInterfaceStyle: style == "dark" ? .dark : .light)
        let type = TypeStyle(), size = leafSize
        let geometry = ReaderTextPageGeometry(size: size, safeAreaInsets: .zero, usesDoublePages: false, style: type)
        let sheets = Typesetter(style: type, ink: UIColor.label.resolvedColor(with: traits)).sheets(of: words, on: geometry.pageSize)
        let sheet = try #require(sheets.first)
        var prints: [UIImage] = []
        for isPassed in [false, true] {
            let leaf = TextLeafViewController(slot: 0, sheets: [sheet], place: place, geometry: geometry, isPassed: isPassed)
            leaf.overrideUserInterfaceStyle = traits.userInterfaceStyle
            let host = try host(leaf)
            defer { host.close() }
            try await settle(leaf.view)
            let edge: ReaderBookSpineView.BindingEdge = place == .left ? .right : place == .right ? .left : .none
            if !isPassed { try await expectMatch(leaf.view, edge: edge) }
            let clip = ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: edge)
            let recipe = try #require(HonbakoLeafPrintComposer.recipe(of: leaf.view, clip: clip, scale: 2))
            prints.append(await Task.detached { HonbakoLeafPrintComposer.render(recipe) }.value)
        }
        #expect(prints[0].pngData() == prints[1].pngData())
    }

    @Test("A text page, in any theme, gives no recipe and keeps its rendered print",
          arguments: ["sepia-light", "sepia-dark", "default-dark"])
    func textPage(theme: String) async throws {
        let parts = theme.split(separator: "-").map(String.init)
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: ReadingPaper.setting)
        defaults.set(parts[0], forKey: ReadingPaper.setting)
        defer { defaults.set(previous, forKey: ReadingPaper.setting) }
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let leaf = ReaderPageViewController(type: .page, host: nil, temporaryPageStore: store)
        leaf.overrideUserInterfaceStyle = parts[1] == "dark" ? .dark : .light
        let host = try host(leaf)
        defer { host.close() }
        leaf.pageView?.setPageText(text: "A page of text.\n\nIt is drawn by its own view, so it is rendered, not composed.")
        try await settle(leaf.view)
        let clip = ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: .none)
        #expect(HonbakoLeafPrintComposer.recipe(of: leaf.view, clip: clip, scale: 2) == nil)
    }

    @Test("A colour page on a coloured surface composes exactly")
    func colourPage() async throws {
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let leaf = ReaderPageViewController(type: .page, host: nil, temporaryPageStore: store)
        let host = try host(leaf)
        defer { host.close() }
        leaf.pageView?.setPageImage(Self.pageArt(size: CGSize(width: 800, height: 600), colour: true))
        try await settle(leaf.view)
        try await expectMatch(leaf.view, edge: .none)
    }

    @Test("A reader's spine and masked pages (filled, stroked and mask shapes) compose bare as the spread print")
    func spineShapes() async throws {
        let controller = UIViewController()
        let host = try host(controller, size: CGSize(width: 600, height: 440))
        defer { host.close() }
        controller.view.backgroundColor = UIColor(white: 0.93, alpha: 1)
        let spine = ReaderBookSpineView()
        controller.view.addSubview(spine)
        spine.update(pageFrames: [CGRect(x: 0, y: 0, width: 300, height: 440), CGRect(x: 300, y: 0, width: 300, height: 440)],
                     enabled: true)
        spine.layoutIfNeeded()
        let edges = CAShapeLayer()
        edges.frame = CGRect(x: 40, y: 40, width: 200, height: 120)
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: 0, y: 0, width: 200, height: 120))
        path.addRect(CGRect(x: 60, y: 30, width: 80, height: 60))
        edges.path = path
        edges.fillRule = .evenOdd
        edges.fillColor = UIColor.systemTeal.cgColor
        edges.strokeColor = UIColor(white: 0.2, alpha: 0.6).cgColor
        edges.lineWidth = 3
        edges.lineCap = .round
        controller.view.layer.addSublayer(edges)
        let masked = UIView(frame: CGRect(x: 320, y: 60, width: 240, height: 320))
        masked.backgroundColor = .systemOrange
        let paper = CAShapeLayer()
        paper.frame = masked.bounds
        paper.path = ReaderBookSpineView.pagePath(in: masked.bounds, bindingEdge: .left)
        masked.layer.mask = paper
        controller.view.addSubview(masked)
        controller.view.layoutIfNeeded()
        let view = controller.view!
        let bounds = CGPath(rect: view.bounds, transform: nil)
        let recipe = try #require(HonbakoLeafPrintComposer.recipe(of: view, clip: bounds, scale: 2, paper: nil))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        let reference = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
            view.layer.render(in: context.cgContext)
        }
        let composed = await Task.detached { HonbakoLeafPrintComposer.render(recipe) }.value
        let difference = try Self.difference(composed, reference)
        print(String(format: "SPINE PRINT worst %d, over 2 levels %d of %d, mean %.3f",
                     difference.worst, difference.over2, difference.count, difference.mean))
        #expect(difference.over2 <= difference.count / 100)
        #expect(difference.mean < 0.5)
    }

    @Test("What the system lays over a page while the reader's bars show is left out of its print")
    func systemOverlayLeftOut() async throws {
        let controller = UIViewController()
        let host = try host(controller)
        defer { host.close() }
        controller.view.backgroundColor = .white
        let zoom = ZoomableScrollView(frame: controller.view.bounds)
        let page = UIImageView(image: Self.pageArt(size: CGSize(width: 300, height: 400)))
        page.frame = zoom.bounds
        zoom.addSubview(page)
        zoom.zoomView = page
        controller.view.addSubview(zoom)
        controller.view.layoutIfNeeded()
        let view = controller.view!, clip = CGPath(rect: view.bounds, transform: nil)
        let bare = try #require(HonbakoLeafPrintComposer.recipe(of: view, clip: clip, scale: 2, paper: nil))
        let shade = UIVisualEffectView(effect: UIBlurEffect(style: .light))
        shade.frame = CGRect(x: 0, y: 0, width: zoom.bounds.width, height: 120)
        zoom.addSubview(shade)
        zoom.layoutIfNeeded()
        #expect(HonbakoLeafPrintComposer.recipe(of: view, clip: clip, scale: 2, paper: nil) == bare)
        controller.view.addSubview(shade)
        #expect(HonbakoLeafPrintComposer.recipe(of: view, clip: clip, scale: 2, paper: nil) == nil)
    }

    @Test("A page read twice gives the same recipe until something on it changes")
    func sameRecipe() async throws {
        let controller = UIViewController()
        let host = try host(controller)
        defer { host.close() }
        controller.view.backgroundColor = .white
        let picture = UIImageView(image: Self.pageArt(size: CGSize(width: 300, height: 400)))
        picture.frame = CGRect(x: 10, y: 20, width: 280, height: 390)
        controller.view.addSubview(picture)
        func recipe() async throws -> HonbakoLeafPrintComposer.Recipe {
            controller.view.layoutIfNeeded()
            CATransaction.flush()
            try await Task.sleep(for: .milliseconds(30))
            let made = HonbakoLeafPrintComposer.recipe(of: controller.view, clip: CGPath(rect: controller.view.bounds, transform: nil), scale: 2)
            return try #require(made)
        }
        let first = try await recipe()
        #expect(try await recipe() == first)
        picture.frame.origin.x += 1
        #expect(try await recipe() != first)
        picture.frame.origin.x -= 1
        #expect(try await recipe() == first)
        picture.image = Self.pageArt(size: CGSize(width: 300, height: 400))
        #expect(try await recipe() != first, "The same drawing in another image may be another page")
    }

    @Test("A print job draws once, away from the main thread, and whoever needs it first waits for it")
    func printJob() {
        final class Notes: @unchecked Sendable { var drawn = 0, onMain = false }
        let notes = Notes()
        let job = HonbakoPrintJob {
            Thread.sleep(forTimeInterval: 0.02)
            notes.drawn += 1
            notes.onMain = Thread.isMainThread
            return "print"
        }
        #expect(job.finished == "print")
        #expect(job.finished == "print")
        #expect(notes.drawn == 1 && !notes.onMain)
    }

    @Test("The book's spread print waits while a leaf moves, then is drawn away from the main thread")
    func spreadPrintWaitsForStillPages() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let controller = UIViewController()
        let host = try host(controller, size: CGSize(width: 600, height: 440))
        defer { host.close() }
        controller.view.backgroundColor = .systemTeal
        let cache = HonbakoBookSpreadCache()
        var still = false
        cache.isStill = { still }
        cache.readerDidSettle { controller.view }
        try await Task.sleep(for: .milliseconds(900))
        #expect(cache.preparedImage == nil, "Not printed while a leaf moves")
        still = true
        let deadline = ContinuousClock.now + .seconds(3)
        while cache.preparedImage == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let image = try #require(cache.preparedImage, "Printed once the pages hold still")
        #expect(image.size == controller.view.bounds.size)
    }

    @Test("A book in the air has the reader printed away from the main thread, and at once where only layer.render can draw it",
          arguments: [true, false])
    func printForABookInTheAir(readable: Bool) async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let controller = UIViewController()
        let host = try host(controller, size: CGSize(width: 600, height: 440))
        defer { host.close() }
        controller.view.backgroundColor = .systemTeal
        if !readable {
            let label = UILabel(frame: CGRect(x: 40, y: 40, width: 400, height: 60))
            label.text = "Text is drawn by its own layer"
            controller.view.addSubview(label)
        }
        let cache = HonbakoBookSpreadCache()
        await cache.prepareAway(controller.view)
        let image = try #require(cache.preparedImage)
        #expect(image.size == controller.view.bounds.size)
        cache.prepare(controller.view)
        #expect(cache.preparedImage === image, "It is current: nothing is drawn again")
    }

    @Test("A spread that only layer.render can draw is put off once, then printed at each settle without waiting")
    func unreadableSpreadIsNotPutOffTwice() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let controller = UIViewController()
        let host = try host(controller, size: CGSize(width: 600, height: 440))
        defer { host.close() }
        let label = UILabel(frame: CGRect(x: 40, y: 40, width: 400, height: 60))
        label.text = "Text is drawn by its own layer"
        controller.view.addSubview(label)
        controller.view.backgroundColor = .white
        let cache = HonbakoBookSpreadCache()
        func printed(within limit: Duration) async throws -> Bool {
            let deadline = ContinuousClock.now + limit
            while cache.preparedImage == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            return cache.preparedImage != nil
        }
        cache.readerDidSettle { controller.view }
        #expect(try await printed(within: .milliseconds(1200)) == false, "Put off at first, in case what can't be read goes")
        #expect(try await printed(within: .seconds(3)), "Printed with layer.render once put off long enough")
        cache.readerDidSettle { controller.view }
        #expect(try await printed(within: .milliseconds(1000)), "The next settle prints it without putting it off")
    }

    private struct Host {
        let window: UIWindow
        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func host(_ controller: UIViewController, size: CGSize? = nil) throws -> Host {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size ?? leafSize))
        window.rootViewController = controller
        window.isHidden = false
        controller.view.frame = window.bounds
        window.layoutIfNeeded()
        return Host(window: window)
    }

    private func settle(_ view: UIView) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline && !Self.edgesReady(in: view)
        try await Task.sleep(for: .milliseconds(400))
        view.layoutIfNeeded()
    }

    private static func edgesReady(in view: UIView) -> Bool {
        var pending = [view]
        while let next = pending.popLast() {
            if let edges = next as? HonbakoPageEdgeBackgroundView, !edges.isReady { return false }
            pending.append(contentsOf: next.subviews)
        }
        return true
    }

    private func rendered(_ view: UIView, edge: ReaderBookSpineView.BindingEdge, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
            context.cgContext.addPath(ReaderBookSpineView.pagePath(in: view.bounds, bindingEdge: edge))
            context.cgContext.clip()
            HonbakoPaperSurface.backgroundColor.setFill()
            context.fill(view.bounds)
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
    }

    private func expectMatch(_ view: UIView, edge: ReaderBookSpineView.BindingEdge) async throws {
        let scale = view.traitCollection.displayScale
        let clip = ReaderBookSpineView.pagePath(in: view.bounds, bindingEdge: edge)
        let made = HonbakoLeafPrintComposer.recipe(of: view, clip: clip, scale: scale)
        let recipe = try #require(made)
        let reference = rendered(view, edge: edge, scale: scale)
        let composed = await Task.detached { HonbakoLeafPrintComposer.render(recipe) }.value
        let difference = try Self.difference(composed, reference)
        print(String(format: "LEAF PRINT %@ worst %d, over 2 levels %d of %d, mean %.3f", String(describing: type(of: view)),
                     difference.worst, difference.over2, difference.count, difference.mean))
        #expect(difference.over2 <= difference.count / 100,
                "\(difference.over2) of \(difference.count) pixels differ by more than 2 levels (worst \(difference.worst))")
        #expect(difference.mean < 0.5, "mean difference \(difference.mean)")
    }

    static func difference(_ a: UIImage, _ b: UIImage) throws
        -> (worst: Int, over2: Int, count: Int, mean: Double) {
        let pa = try pixels(a), pb = try pixels(b)
        try #require(pa.width == pb.width && pa.height == pb.height)
        var worst = 0, over = 0, total = 0
        let count = pa.width * pa.height
        for pixel in 0..<count {
            var largest = 0
            for channel in 0..<4 {
                largest = max(largest, abs(Int(pa.bytes[pixel * 4 + channel]) - Int(pb.bytes[pixel * 4 + channel])))
            }
            total += largest
            worst = max(worst, largest)
            if largest > 2 { over += 1 }
        }
        return (worst, over, count, Double(total) / Double(max(1, count)))
    }

    private static func pixels(_ image: UIImage) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let cg = try #require(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let context = try #require(CGContext(data: &bytes, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                             bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return (bytes, cg.width, cg.height)
    }

    static func pageArt(size: CGSize, colour: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            (colour ? UIColor(red: 0.95, green: 0.85, blue: 0.7, alpha: 1) : UIColor.white).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setStroke()
            context.cgContext.setLineWidth(6)
            context.cgContext.stroke(CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3))
            for row in 0..<3 {
                let panel = CGRect(x: 30, y: 30 + CGFloat(row) * (size.height - 60) / 3,
                                   width: size.width - 60, height: (size.height - 60) / 3 - 20)
                context.cgContext.setLineWidth(4)
                context.cgContext.stroke(panel)
                for line in 0..<8 {
                    let y = panel.minY + 12 + CGFloat(line) * 9
                    context.cgContext.move(to: CGPoint(x: panel.minX + 20, y: y))
                    context.cgContext.addLine(to: CGPoint(x: panel.maxX - 20 - CGFloat(line * 17), y: y))
                }
                context.cgContext.setLineWidth(2)
                context.cgContext.strokePath()
            }
            (colour ? UIColor.systemRed : UIColor.black).setFill()
            context.fill(CGRect(x: size.width * 0.6, y: size.height * 0.7, width: size.width * 0.25, height: size.height * 0.15))
        }
    }
}
