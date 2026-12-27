import Combine
import UIKit

class ZoomableScrollView: UIScrollView, UIScrollViewDelegate {
    var zoomView: UIView? {
        didSet {
            zoomView?.isUserInteractionEnabled = true
            appliedGeometry = nil
        }
    }

    var zoomEnabled = true {
        didSet { updateInteraction() }
    }

    var doubleTapEnabled: Bool {
        get { false }
        set {}
    }

    var pageContentFrame: (() -> CGRect?)?

    private(set) var baselineZoomScale: CGFloat = 1

    var pageSizingOverride: ReaderPageSizing? {
        didSet {
            guard oldValue != pageSizingOverride else { return }
            updatePageSizing(resetZoom: true)
        }
    }

    var effectivePageSizing: ReaderPageSizing { pageSizingOverride ?? savedSizing }

    private var savedSizing = Choices.pageSizing.value
    private var appliedGeometry: ReaderPageSizingGeometry?
    private var appliedSizing: ReaderPageSizing?
    private var settingObserver: AnyCancellable?

    override init(frame: CGRect) {
        super.init(frame: frame)
        (minimumZoomScale, maximumZoomScale, bouncesZoom) = (1, 1, false)
        delegate = self
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        insetsLayoutMarginsFromSafeArea = false
        if #available(iOS 27.0, *) {
            for effect in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { effect.isHidden = true }
        }
        updateInteraction()
        settingObserver = NotificationCenter.default
            .publisher(for: Notification.Name(Choices.pageSizing.key))
            .sink { [weak self] _ in
                guard let self else { return }
                savedSizing = Choices.pageSizing.value
                if pageSizingOverride == nil { updatePageSizing(resetZoom: true) }
            }
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Honbako builds its screens in code")
    }

    private func updateInteraction() {
        let scrolls = zoomEnabled || isReadingZoomed
        isScrollEnabled = scrolls
        panGestureRecognizer.isEnabled = scrolls
        disablePinch()
    }

    private func disablePinch() {
        if pinchGestureRecognizer?.isEnabled == true { pinchGestureRecognizer?.isEnabled = false }
    }

    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        if gestureRecognizer is UIPinchGestureRecognizer { gestureRecognizer.isEnabled = false }
    }

    func permitsPagePan(velocity: CGPoint, touchCount: Int = 1) -> Bool {
        if isReadingZoomed || abs(velocity.y) > abs(velocity.x) { return true }
        guard (appliedSizing ?? effectivePageSizing) == .fit, touchCount <= 1 else { return false }
        let range = contentSize.width + contentInset.left + contentInset.right - bounds.width
        return range > 1 / max(1, traitCollection.displayScale)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let pan = panGestureRecognizer
            guard permitsPagePan(velocity: pan.velocity(in: self), touchCount: pan.numberOfTouches) else { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func updatePageSizing(resetZoom: Bool = false) {
        applyPageSizing(effectivePageSizing, resetZoom: resetZoom)
    }

    func applyPageSizing(_ sizing: ReaderPageSizing, resetZoom: Bool) {
        guard let zoomView, let pageFrame = pageContentFrame?(),
              let geometry = ReaderPageSizingGeometry(viewportSize: bounds.size, contentSize: zoomView.bounds.size,
                                                       pageFrame: pageFrame) else { return }
        guard resetZoom || geometry != appliedGeometry || sizing != appliedSizing else {
            centerView()
            return
        }
        let previousHeight = contentSize.height
        let previousTop = contentOffset.y + contentInset.top
        let wasSized = appliedGeometry != nil

        let scale = geometry.baselineScale(for: sizing)
        panelFocus = nil
        pinchZoom = nil
        appliedGeometry = geometry
        appliedSizing = sizing
        baselineZoomScale = scale
        minimumZoomScale = scale
        maximumZoomScale = scale
        if zoomScale != scale { zoomScale = scale }
        isDirectionalLockEnabled = sizing == .fill
        alwaysBounceVertical = sizing == .fill
        bounces = sizing == .fill
        disablePinch()
        centerView()

        var offset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        if sizing == .fill {
            offset.x = pageFrame.midX * scale - bounds.width / 2
            if !resetZoom, wasSized, previousHeight > 0 {
                offset.y = previousTop / previousHeight * contentSize.height - contentInset.top
            } else {
                offset.y = pageFrame.minY * scale - contentInset.top
            }
        }
        setContentOffset(clamped(offset), animated: false)
    }

    func centerView() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        var insets = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if let focus = panelFocus {
            let scale = zoomScale
            insets.left = max(insets.left, bounds.width / 2 - focus.midX * scale)
            insets.right = max(insets.right, focus.midX * scale + bounds.width / 2 - contentSize.width)
            insets.top = max(insets.top, bounds.height / 2 - focus.midY * scale)
            insets.bottom = max(insets.bottom, focus.midY * scale + bounds.height / 2 - contentSize.height)
        }
        if contentInset != insets { contentInset = insets }
    }

    func clamped(_ offset: CGPoint) -> CGPoint {
        let minimum = CGPoint(x: -contentInset.left, y: -contentInset.top)
        let maximum = CGPoint(x: max(minimum.x, contentSize.width + contentInset.right - bounds.width),
                              y: max(minimum.y, contentSize.height + contentInset.bottom - bounds.height))
        return CGPoint(x: min(max(offset.x, minimum.x), maximum.x), y: min(max(offset.y, minimum.y), maximum.y))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePageSizing()
        disablePinch()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, isReadingZoomed || heldZoom != nil || panelFocus != nil { endReadingZoom(animated: false) }
    }

    static let readingZoomFactor: CGFloat = 2

    var isReadingZoomed: Bool { zoomScale > baselineZoomScale + 0.01 }

    var canReadingZoom: Bool { zoomView != nil && appliedGeometry != nil && pageContentFrame?() != nil }

    private var heldZoom: (page: CGPoint, finger: CGPoint)?

    private var zoomAnimates: Bool { !UIAccessibility.isReduceMotionEnabled }

    func toggleReadingZoom(at location: CGPoint) {
        if isReadingZoomed || panelFocus != nil {
            endReadingZoom(animated: zoomAnimates)
            return
        }
        guard let zoomView, canReadingZoom else { return }
        let scale = prepareReadingZoom()
        let point = zoomView.convert(location, from: self)
        let shown = CGPoint(x: location.x - bounds.minX, y: location.y - bounds.minY)
        zoom(to: CGRect(x: point.x - shown.x / scale, y: point.y - shown.y / scale,
                        width: bounds.width / scale, height: bounds.height / scale),
             animated: zoomAnimates)
    }

    @discardableResult
    func beginHeldZoom(at finger: CGPoint) -> Bool {
        guard heldZoom == nil, !isReadingZoomed, let zoomView, let superview, canReadingZoom else { return false }
        heldZoom = (zoomView.convert(finger, from: superview), finger)
        _ = prepareReadingZoom()
        let show = { self.moveHeldZoom(to: finger) }
        if zoomAnimates {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction],
                           animations: show)
        } else {
            show()
        }
        return true
    }

    func moveHeldZoom(to finger: CGPoint) {
        guard let held = heldZoom else { return }
        let scale = maximumZoomScale
        if zoomScale != scale { zoomScale = scale }
        let page = CGPoint(x: held.page.x + (finger.x - held.finger.x) / baselineZoomScale,
                           y: held.page.y + (finger.y - held.finger.y) / baselineZoomScale)
        let shown = CGPoint(x: finger.x - frame.minX, y: finger.y - frame.minY)
        setContentOffset(clamped(CGPoint(x: page.x * scale - shown.x, y: page.y * scale - shown.y)), animated: false)
    }

    func endHeldZoom() {
        guard heldZoom != nil else { return }
        endReadingZoom(animated: zoomAnimates)
    }

    func endReadingZoom(animated: Bool) {
        heldZoom = nil
        pinchZoom = nil
        if panelFocus != nil, !isReadingZoomed {
            panelFocus = nil
            let reset = { self.updatePageSizing(resetZoom: true) }
            if animated { UIView.animate(withDuration: 0.25, animations: reset) } else { reset() }
            return
        }
        panelFocus = nil
        guard isReadingZoomed else { return finishReadingZoom() }
        setZoomScale(baselineZoomScale, animated: animated)
        if !animated { finishReadingZoom() }
    }

    private func prepareReadingZoom(upTo factor: CGFloat = readingZoomFactor) -> CGFloat {
        let scale = baselineZoomScale * factor
        maximumZoomScale = scale
        isScrollEnabled = true
        panGestureRecognizer.isEnabled = true
        isDirectionalLockEnabled = false
        bounces = true
        disablePinch()
        return scale
    }

    private func finishReadingZoom() {
        panelFocus = nil
        maximumZoomScale = baselineZoomScale
        if zoomScale != baselineZoomScale { zoomScale = baselineZoomScale }
        isDirectionalLockEnabled = appliedSizing == .fill
        bounces = appliedSizing == .fill
        updateInteraction()
        centerView()
    }

    static let pinchZoomLimit: CGFloat = 4
    static let pinchZoomRest: CGFloat = 1.08

    private var pinchZoom: (page: CGPoint, zoom: CGFloat, spread: CGFloat, touches: Int)?
    var isPinchZooming: Bool { pinchZoom != nil }

    var isZoomGliding: Bool { zoomView?.layer.animationKeys()?.contains { $0.hasPrefix("transform") } == true }

    @discardableResult
    func beginPinchZoom(spread: CGFloat, at fingers: CGPoint, touches: Int = 2) -> Bool {
        guard let zoomView, let superview, canReadingZoom, panelFocus == nil, spread > 0 else { return false }
        heldZoom = nil
        _ = prepareReadingZoom(upTo: Self.pinchZoomLimit)
        pinchZoom = (zoomView.convert(fingers, from: superview), zoomScale, spread, touches)
        return true
    }

    func movePinchZoom(spread: CGFloat, at fingers: CGPoint, touches: Int = 2) {
        guard let held = pinchZoom else { return }
        guard held.touches == touches else {
            beginPinchZoom(spread: spread, at: fingers, touches: touches)
            return
        }
        let scale = min(max(held.zoom * spread / held.spread, baselineZoomScale), baselineZoomScale * Self.pinchZoomLimit)
        if zoomScale != scale { zoomScale = scale }
        let shown = CGPoint(x: fingers.x - frame.minX, y: fingers.y - frame.minY)
        setContentOffset(clamped(CGPoint(x: held.page.x * scale - shown.x, y: held.page.y * scale - shown.y)), animated: false)
    }

    func endPinchZoom() {
        guard pinchZoom != nil else { return }
        pinchZoom = nil
        guard zoomScale < baselineZoomScale * Self.pinchZoomRest else { return }
        if zoomAnimates, zoomScale > baselineZoomScale {
            setZoomScale(baselineZoomScale, animated: true)
        } else {
            endReadingZoom(animated: false)
        }
    }

    static let panelZoomLimit: CGFloat = 8

    private(set) var panelFocus: CGRect? {
        didSet {
            guard oldValue != nil, panelFocus == nil, let ended = onPanelFitEnded else { return }
            onPanelFitEnded = nil
            ended()
        }
    }
    var isPanelFitted: Bool { panelFocus != nil }
    private var panelGlideUnderWay: (end: CFTimeInterval, duration: TimeInterval) = (0, 0)
    var onPanelFitEnded: (() -> Void)?

    @discardableResult
    func fitPanel(_ rect: CGRect, scale: CGFloat, animated: Bool, duration: TimeInterval = 0.45, completion: (() -> Void)? = nil) -> Bool {
        guard zoomView != nil, canReadingZoom else { return false }
        heldZoom = nil
        pinchZoom = nil
        minimumZoomScale = baselineZoomScale
        maximumZoomScale = max(baselineZoomScale, scale)
        isScrollEnabled = true
        panGestureRecognizer.isEnabled = true
        isDirectionalLockEnabled = false
        disablePinch()
        panelFocus = rect
        let apply = {
            self.zoomScale = scale
            self.centerView()
            let size = self.bounds.size
            self.contentOffset = CGPoint(x: rect.midX * scale - size.width / 2, y: rect.midY * scale - size.height / 2)
        }
        guard animated else {
            apply()
            completion?()
            return true
        }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: apply) { _ in completion?() }
        } else {
            UIView.animate(withDuration: panelGlide(of: duration), delay: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseInOut], animations: apply) { _ in completion?() }
        }
        return true
    }

    var shownContent: CGRect {
        let scale = max(zoomScale, 0.0001)
        return CGRect(x: contentOffset.x / scale, y: contentOffset.y / scale, width: bounds.width / scale, height: bounds.height / scale)
    }

    private func panelGlide(of duration: TimeInterval) -> TimeInterval {
        let now = CACurrentMediaTime()
        let glide = panelGlideUnderWay.end > now ? max(duration, panelGlideUnderWay.duration) : duration
        panelGlideUnderWay = (now + glide, glide)
        return glide
    }

    private var isPanelGliding: Bool {
        isZoomGliding || layer.animationKeys()?.contains { $0.hasPrefix("bounds") } == true
    }

    func panelGlideEnds(after duration: TimeInterval) async {
        try? await Task.sleep(for: .seconds(duration))
        let latest = ContinuousClock.now + .seconds(1)
        while !Task.isCancelled, window != nil, isPanelGliding, ContinuousClock.now < latest {
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    @discardableResult
    func endPanelFit(animated: Bool, duration: TimeInterval = 0.4) -> TimeInterval {
        guard isReadingZoomed || panelFocus != nil else {
            finishReadingZoom()
            return 0
        }
        if animated, UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.25, options: .transitionCrossDissolve) {
                self.endReadingZoom(animated: false)
            }
            return 0.25
        }
        guard animated else {
            endReadingZoom(animated: false)
            return 0
        }
        let glide = panelGlide(of: duration)
        UIView.animate(withDuration: glide, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseInOut]) {
            self.endReadingZoom(animated: false)
            self.updatePageSizing(resetZoom: true)
        }
        return glide
    }

    private var staysPut: Bool {
        appliedSizing == .fit && !isReadingZoomed && heldZoom == nil && pinchZoom == nil && panelFocus == nil
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard staysPut else { return }
        let rest = CGPoint(x: (contentSize.width - bounds.width) / 2, y: (contentSize.height - bounds.height) / 2)
        if abs(contentOffset.x - rest.x) > 0.5 || abs(contentOffset.y - rest.y) > 0.5 { contentOffset = rest }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { zoomView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerView() }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if heldZoom == nil, pinchZoom == nil, !isReadingZoomed, panelFocus == nil { finishReadingZoom() }
    }
}
