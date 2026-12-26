import UIKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
final class HonbakoBookSpreadCache {
    private struct Key: Equatable {
        let view: ObjectIdentifier
        let size: CGSize
        let insets: UIEdgeInsets
        let scale: CGFloat
        let style: UIUserInterfaceStyle
        let generation: Int
    }

    private var cached: (image: UIImage, key: Key)?
    private var generation = 0
    private var drawing: Task<Void, Never>?
    private var timer: Timer?
    private var memoryObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    var isTransitioning = false {
        didSet { if !isTransitioning, pendingSurface != nil { schedule() } }
    }
    var cachesSurface: () -> Bool = { true }
    var isStill: () -> Bool = { true }
    var movesWithBars: () -> Bool = { true }
    private var pendingSurface: (() -> UIView?)?
    private var unreadable = 0
    private var rendersHere: ObjectIdentifier?

    init() {
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cached = nil }
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.invalidate() }
        }
    }

    deinit {
        timer?.invalidate()
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
        if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
    }

    func invalidate() {
        generation &+= 1
        cached = nil
        drawing?.cancel()
        drawing = nil
        timer?.invalidate()
        timer = nil
    }

    func readerDidSettle(surface: @escaping () -> UIView?) {
        invalidate()
        unreadable = 0
        guard cachesSurface(), !UIAccessibility.isReduceMotionEnabled else { pendingSurface = nil; return }
        pendingSurface = surface
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.captureIfIdle() }
        }
        RunLoop.main.add(timer, forMode: .default)
        self.timer = timer
    }

    private func captureIfIdle() {
        timer = nil
        guard !isTransitioning else { return }
        guard isStill() else { schedule(); return }
        guard cachesSurface(), let surface = pendingSurface?(), surface.window != nil,
              UIApplication.shared.applicationState == .active else { return }
        let putsOff = unreadable < 4 && rendersHere != ObjectIdentifier(surface)
        if !capture(surface, away: true, orPutOff: putsOff) {
            unreadable += 1
            schedule()
            return
        }
        pendingSurface = nil
    }

    var preparedImage: UIImage? { cached?.image }

    func preparedImage(for surface: UIView) -> UIImage? {
        cached.flatMap { $0.key == key(for: surface) ? $0.image : nil }
    }

    func prepare(_ surface: UIView?) {
        guard let surface, cachesSurface() else { return }
        surface.layoutIfNeeded()
        if let cached, cached.key == key(for: surface) { return }
        timer?.invalidate(); timer = nil; pendingSurface = nil
        capture(surface)
    }

    func prepareAway(_ surface: UIView?) async {
        guard let surface, cachesSurface() else { return }
        surface.layoutIfNeeded()
        if let cached, cached.key == key(for: surface) { return }
        timer?.invalidate(); timer = nil; pendingSurface = nil
        capture(surface, away: true, priority: .userInitiated)
        await drawing?.value
    }

    @discardableResult
    func capture(_ surface: UIView?, away: Bool = false, orPutOff: Bool = false, priority: TaskPriority = .utility) -> Bool {
        guard let surface, !UIAccessibility.isReduceMotionEnabled else { return true }
        drawing?.cancel()
        drawing = nil
        if away, surface.bounds.width > 1, surface.bounds.height > 1 {
            surface.layoutIfNeeded()
            let key = key(for: surface)
            if let recipe = HonbakoLeafPrintComposer.recipe(of: surface, clip: CGPath(rect: surface.bounds, transform: nil),
                                                            scale: Self.scale(for: surface), paper: nil) {
                if rendersHere == ObjectIdentifier(surface) { rendersHere = nil }
                let paper = HonbakoBookOpeningAnimator.readerBackground(of: surface)
                drawing = Task { @MainActor [weak self, weak surface] in
                    let image = await Task.detached(priority: priority) { () -> UIImage? in
                        let image = HonbakoLeafPrintComposer.renderForScreen(recipe, on: paper)
                        if let picture = image?.cgImage { _ = HonbakoScreenPrint.flight(of: picture) }
                        return image
                    }.value
                    guard let self, let image, !Task.isCancelled, let surface, self.key(for: surface) == key else { return }
                    drawing = nil
                    cached = (image, key)
                    #if DEBUG
                    ReaderSpreadDebugLog.note("SPREADCACHE drawn away")
                    #endif
                }
                return true
            }
            #if DEBUG
            ReaderSpreadDebugLog.note("SPREADCACHE \(orPutOff ? "put off" : "drawn here"): \(HonbakoLeafPrintComposer.debugDeclined ?? "?")")
            #endif
            if orPutOff { return false }
            rendersHere = ObjectIdentifier(surface)
        }
        #if DEBUG
        let interval = HonbakoMotionSignpost.begin("BookSpreadPrecapture")
        defer { HonbakoMotionSignpost.end("BookSpreadPrecapture", interval) }
        #endif
        guard let image = Self.render(surface) else { return true }
        cached = (image, key(for: surface))
        return true
    }

    func image(for surface: UIView) -> UIImage? {
        surface.layoutIfNeeded()
        if let cached, cached.key == key(for: surface) {
            #if DEBUG
            HonbakoMotionSignpost.event("BookSpreadReused")
            #endif
            return cached.image
        }
        #if DEBUG
        let interval = HonbakoMotionSignpost.begin("BookSpreadCapture")
        defer { HonbakoMotionSignpost.end("BookSpreadCapture", interval) }
        #endif
        return Self.render(surface)
    }

    private func key(for surface: UIView) -> Key {
        Key(view: ObjectIdentifier(surface), size: surface.bounds.size,
            insets: movesWithBars() ? surface.safeAreaInsets : surface.window?.safeAreaInsets ?? surface.safeAreaInsets,
            scale: Self.scale(for: surface), style: surface.traitCollection.userInterfaceStyle,
            generation: generation)
    }

    private static func scale(for view: UIView) -> CGFloat { min(3, max(1, view.traitCollection.displayScale)) }

    static func render(_ view: UIView) -> UIImage? {
        guard view.bounds.width > 1, view.bounds.height > 1 else { return nil }
        view.layoutIfNeeded()
        let scale = scale(for: view), paper = HonbakoBookOpeningAnimator.readerBackground(of: view)
        if let recipe = HonbakoLeafPrintComposer.recipe(of: view, clip: CGPath(rect: view.bounds, transform: nil), scale: scale, paper: nil) {
            return HonbakoLeafPrintComposer.renderForScreen(recipe, on: paper)
        }
        let size = CGSize(width: (view.bounds.width * scale).rounded(), height: (view.bounds.height * scale).rounded())
        return HonbakoScreenPrint.image(width: Int(size.width), height: Int(size.height)) { context in
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: -view.bounds.minX, y: -view.bounds.minY)
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            paper.setFill()
            context.fill(view.bounds)
            view.layer.render(in: context)
        }.map { UIImage(cgImage: $0, scale: scale, orientation: .up) }
    }

    static func snapshot(_ view: UIView) -> UIImage? {
        guard view.bounds.width > 1, view.bounds.height > 1 else { return nil }
        view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat(); format.scale = min(2, view.traitCollection.displayScale)
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            view.layer.render(in: context.cgContext)
        }
    }
}

final class HonbakoReaderTouchObserver: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var touchesLifted: () -> Void = {}
    var touchesPages: (UITouch) -> Bool = { _ in true }
    private var active = 0
    private var touchedPages = false

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        active += touches.count
        if !touchedPages { touchedPages = touches.contains(where: touchesPages) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { release(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { release(touches) }

    private func release(_ touches: Set<UITouch>) {
        active = max(0, active - touches.count)
        guard active == 0 else { return }
        if touchedPages { touchesLifted() }
        touchedPages = false
        state = .failed
    }

    override func reset() {
        super.reset()
        if active > 0 {
            active = 0
            if touchedPages { touchesLifted() }
        }
        touchedPages = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

final class HonbakoScaledSnapshotView: UIView {
    private let snapshot: UIView?
    private let snapshotSize: CGSize

    init(source: UIView?) {
        let snapshot = source.flatMap { $0.window == nil || $0.isHidden ? nil : $0.snapshotView(afterScreenUpdates: false) }
        self.snapshot = snapshot
        snapshotSize = source?.bounds.size ?? .zero
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        if let snapshot {
            addSubview(snapshot)
        } else if let source, let image = Self.render(hidden: source) {
            let view = UIImageView(image: image)
            view.contentMode = .scaleToFill
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    private static func render(hidden source: UIView) -> UIImage? {
        let wasHidden = source.isHidden
        source.isHidden = false
        defer { source.isHidden = wasHidden }
        return HonbakoBookSpreadCache.snapshot(source)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let snapshot, snapshotSize.width > 0, snapshotSize.height > 0 else { return }
        snapshot.bounds = CGRect(origin: .zero, size: snapshotSize)
        snapshot.center = CGPoint(x: bounds.midX, y: bounds.midY)
        snapshot.transform = CGAffineTransform(scaleX: bounds.width / snapshotSize.width,
                                               y: bounds.height / snapshotSize.height)
    }
}
