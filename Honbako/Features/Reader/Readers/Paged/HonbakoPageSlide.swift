import UIKit

@MainActor
final class HonbakoPageSlide: NSObject {
    static let duration: TimeInterval = 0.35

    private weak var pager: UIPageViewController?
    private let strip = UIView()
    private var glides: [String] = []
    private var glideID = 0
    private var arrived: (() -> Void)?

    private var ahead: (recipe: HonbakoLeafPrintComposer.Recipe, job: HonbakoPrintJob<UIImage>)?
    private var lookAhead: Task<Void, Never>?
    private var turnsAreAskedFor = false
    #if DEBUG
    private(set) var debugPrintsReady = 0
    #endif

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(letGoOfPrint),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    var isMoving: Bool { !glides.isEmpty }

    func turn(_ pager: UIPageViewController, to target: UIViewController,
              direction: UIPageViewController.NavigationDirection, mount: () -> Void = {}, arrived: @escaping () -> Void) {
        take(pager)
        guard let surface = pager.view, let leaving = pager.viewControllers?.first?.view, !surface.bounds.isEmpty,
              let pages = surface.subviews.first(where: { $0 is UIScrollView }) else {
            stop()
            mount()
            pager.setViewControllers([target], direction: direction, animated: false)
            arrived()
            return
        }
        let bounds = CGRect(origin: .zero, size: surface.bounds.size)
        let vertical = pager.navigationOrientation == .vertical
        let length = vertical ? bounds.height : bounds.width
        let travel = direction == .forward ? length : -length
        let scale = strip.subviews.count < 3 ? max(1, surface.traitCollection.displayScale) : 1
        let print = UIImageView(image: printAhead(of: leaving, in: bounds) ?? Self.print(of: leaving, in: bounds, scale: scale))
        turnsAreAskedFor = true

        mount()
        pager.setViewControllers([target], direction: direction, animated: false)
        surface.layoutIfNeeded()

        if strip.superview !== surface {
            strip.isUserInteractionEnabled = false
            strip.accessibilityElementsHidden = true
            surface.addSubview(strip)
        }
        strip.frame = bounds
        print.frame = bounds
        strip.addSubview(print)
        let behind = strip.layer.presentation().map { vertical ? $0.position.y - strip.layer.position.y : $0.position.x - strip.layer.position.x } ?? 0
        for passed in strip.subviews {
            passed.frame = vertical ? passed.frame.offsetBy(dx: 0, dy: -travel) : passed.frame.offsetBy(dx: -travel, dy: 0)
            let place = vertical ? passed.frame.minY : passed.frame.minX
            let seenAt = place + (isMoving ? behind : 0) + travel
            if abs(place) < length / 2 || (travel > 0 ? seenAt <= -length : seenAt >= length) { passed.removeFromSuperview() }
        }

        glideID += 1
        let key = "honbako.slide.\(glideID)"
        glides.append(key)
        self.arrived = arrived
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.glideEnded(key) }
        }
        for layer in [pages.layer, strip.layer] {
            let glide = CABasicAnimation(keyPath: vertical ? "position.y" : "position.x")
            glide.fromValue = travel
            glide.toValue = 0
            glide.isAdditive = true
            glide.fillMode = .backwards
            glide.duration = Self.duration
            glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.3, 1)
            glide.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            layer.add(glide, forKey: key)
        }
        CATransaction.commit()
        lookAheadFromPage(in: pager)
    }

    func pageRests(in pager: UIPageViewController) {
        guard turnsAreAskedFor || UserDefaults.standard.string(forKey: "Reader.tapZones") ?? "disabled" != "disabled" else { return }
        lookAheadFromPage(in: pager)
    }

    private func take(_ pager: UIPageViewController) {
        guard self.pager !== pager else { return }
        stop()
        self.pager = pager
    }

    func stop() {
        letGoOfPrint()
        let keys = glides
        glides = []
        arrived = nil
        for key in keys {
            strip.layer.removeAnimation(forKey: key)
            pager?.view.subviews.first { $0 is UIScrollView }?.layer.removeAnimation(forKey: key)
        }
        clear()
    }

    private func glideEnded(_ key: String) {
        guard let index = glides.firstIndex(of: key) else { return }
        glides.remove(at: index)
        guard glides.isEmpty else { return }
        clear()
        let arrived = arrived
        self.arrived = nil
        arrived?()
    }

    private func clear() {
        strip.subviews.forEach { $0.removeFromSuperview() }
        strip.removeFromSuperview()
    }

    private func lookAheadFromPage(in pager: UIPageViewController) {
        lookAhead?.cancel()
        guard !(pager is HonbakoPageCurlViewController) else { return }
        take(pager)
        lookAhead = Task { [weak self, weak pager] in
            for wait in [50, 600] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard !Task.isCancelled, let self, let pager else { return }
                printAhead(in: pager)
            }
        }
    }

    private func printAhead(in pager: UIPageViewController) {
        guard let surface = pager.viewIfLoaded, surface.window != nil, let page = pager.viewControllers?.first?.view,
              page.frame.size == surface.bounds.size, !Self.isTouched(surface), !Self.isZoomed(page),
              let recipe = Self.recipe(of: page), recipe != ahead?.recipe else { return }
        ahead = (recipe, HonbakoPrintJob { HonbakoLeafPrintComposer.render(recipe) })
    }

    private func printAhead(of page: UIView, in bounds: CGRect) -> UIImage? {
        lookAhead?.cancel()
        defer { ahead = nil }
        guard let ahead, page.frame.size == bounds.size else { return nil }
        page.layoutIfNeeded()
        guard Self.recipe(of: page) == ahead.recipe else { return nil }
        #if DEBUG
        debugPrintsReady += 1
        #endif
        return ahead.job.finished
    }

    @objc private func letGoOfPrint() {
        lookAhead?.cancel()
        ahead = nil
    }

    private static func recipe(of page: UIView) -> HonbakoLeafPrintComposer.Recipe? {
        HonbakoLeafPrintComposer.recipe(of: page, clip: CGPath(rect: page.bounds, transform: nil),
                                        scale: max(1, page.traitCollection.displayScale))
    }

    private static func isTouched(_ surface: UIView) -> Bool {
        surface.subviews.contains { ($0 as? UIScrollView).map { $0.isTracking || $0.isDragging || $0.isDecelerating } ?? false }
    }

    private static func isZoomed(_ page: UIView) -> Bool {
        if let scroll = page as? UIScrollView, scroll.zoomScale > scroll.minimumZoomScale + 0.001 { return true }
        return page.subviews.contains(where: isZoomed)
    }

    private static func print(of page: UIView, in bounds: CGRect, scale: CGFloat) -> UIImage {
        let frame = page.frame
        if frame.size != bounds.size {
            page.frame = bounds
            page.layoutIfNeeded()
        }
        defer { if frame.size != bounds.size { page.frame = frame } }
        return HonbakoLeafPrintComposer.snapshot(of: page, scale: scale)
    }
}
