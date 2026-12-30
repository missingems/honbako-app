import SwiftUI
import UIKit

extension ReaderViewController {
    var honbakoOffersPanels: Bool { book?.pairsPages == false }

    var honbakoPanelsAreOn: Bool { controls.panelsOn && honbakoOffersPanels }

    func honbakoStartPanels() {
        guard acceptsReaderInput, honbakoOffersPanels, readingMode == .ltr || readingMode == .rtl else { return }
        controls.panelsOn = true
        controls.panelPlace = nil
        controls.panelsWait = false
        coverPageForPanels()
        guard let target = panelTarget else {
            hideReaderBars(suspendingImages: false)
            honbakoPageDidSettle?()
            showPanelNote(String(localized: "Tap the sides to move. Pinch to stop."))
            return
        }
        hideReaderBars(suspendingImages: false)
        honbakoHandlePanelStep(forward: true, from: target)
        if UserDefaults.standard.bool(forKey: HonbakoPanelClueView.seenKey) {
            showPanelNote(String(localized: "Tap the sides to move. Pinch to stop."))
        } else {
            showPanelClue()
        }
    }

    func honbakoStopPanels(endingFit: Bool = true) {
        guard controls.panelsOn else { return }
        controls.panelsOn = false
        controls.panelPlace = nil
        controls.panelSwipes?.removeFromSuperview()
        controls.panelSwipes = nil
        honbakoHidePanelClue()
        honbakoResetPanelFlow(endingFit: endingFit)
        honbakoPageDidSettle?()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Panel by Panel stopped"))
    }

    private func coverPageForPanels() {
        controls.panelSwipes?.removeFromSuperview()
        guard let page = reader?.view else { return }
        let cover = HonbakoPanelSwipeView(frame: view.bounds)
        cover.onSwipe = { [weak self] direction in
            guard let self, honbakoPanelsAreOn, acceptsReaderInput else { return }
            let target = panelTarget
            guard target != nil || controls.panelTurnInFlight else { return }
            honbakoHandlePanelStep(forward: (direction == .right) == readsRightToLeft, from: target)
        }
        cover.isNeeded = { [weak self] in
            guard let self else { return false }
            return panelTarget != nil || controls.panelTurnInFlight && !showsAd
        }
        cover.underneath = { [weak page, weak cover] point in
            guard let page, let cover else { return nil }
            return page.hitTest(cover.convert(point, to: page), with: nil)
        }
        view.insertSubview(cover, aboveSubview: page)
        controls.panelSwipes = cover
    }

    private func showPanelNote(_ text: String) {
        controls.panelNote.show(text, in: view, overControls: !barsHidden, duration: 2.4)
    }

    private func showPanelClue() {
        guard controls.panelClue == nil else { return }
        let clue = UIHostingController(rootView: HonbakoPanelClueView(readsRightToLeft: readsRightToLeft))
        clue.view.backgroundColor = .clear
        clue.view.isUserInteractionEnabled = false
        clue.view.frame = view.bounds
        clue.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clue.view.alpha = 0
        addChild(clue)
        view.addSubview(clue.view)
        clue.didMove(toParent: self)
        controls.panelClue = clue
        UIView.animate(withDuration: 0.35, delay: 0.2, options: [.allowUserInteraction]) { clue.view.alpha = 1 }
        UIAccessibility.post(notification: .announcement, argument: HonbakoPanelClueView.spoken(readsRightToLeft: readsRightToLeft))
    }

    @discardableResult
    func honbakoHidePanelClue() -> Bool {
        guard let clue = controls.panelClue else { return false }
        controls.panelClue = nil
        UserDefaults.standard.set(true, forKey: HonbakoPanelClueView.seenKey)
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            clue.view.alpha = 0
        } completion: { _ in
            clue.willMove(toParent: nil)
            clue.view.removeFromSuperview()
            clue.removeFromParent()
        }
        return true
    }

    private var panelTarget: (zoom: ZoomableScrollView, page: ReaderPageView)? {
        guard honbakoOffersPanels, let paged = book, !paged.showsAd,
              let zoom = paged.zoomTarget as? ZoomableScrollView, zoom.canReadingZoom,
              let page = zoom.zoomView as? ReaderPageView, page.honbakoPanelKey != nil,
              zoom.bounds.width >= view.bounds.width * 0.8 else { return nil }
        return (zoom, page)
    }

    func honbakoIsPanelSideTap(at location: CGPoint) -> Bool {
        panelSide(at: location) != nil
    }

    private func panelSide(at location: CGPoint) -> (forward: Bool, target: (zoom: ZoomableScrollView, page: ReaderPageView)?)? {
        guard honbakoPanelsAreOn, !showsAd else { return nil }
        let target = panelTarget
        guard target != nil || controls.panelTurnInFlight else { return nil }
        let third = view.bounds.width / 3
        let leftSide: Bool
        if location.x < third { leftSide = true } else if location.x > view.bounds.width - third { leftSide = false } else { return nil }
        return (leftSide == readsRightToLeft, target)
    }

    func honbakoHandlePanelTap(at location: CGPoint) -> Bool {
        guard let (forward, target) = panelSide(at: location) else { return false }
        honbakoHandlePanelStep(forward: forward, from: target)
        return true
    }

    func honbakoStepPanels(forward: Bool) -> Bool {
        guard honbakoPanelsAreOn, !controls.panelOwnTurn, !showsAd else { return false }
        let target = panelTarget
        guard target != nil || controls.panelTurnInFlight else { return false }
        if controls.panelStepsWaiting < 4 { honbakoHandlePanelStep(forward: forward, from: target) }
        return true
    }

    private func honbakoHandlePanelStep(forward: Bool, from target: (zoom: ZoomableScrollView, page: ReaderPageView)?) {
        controls.scrubber.cancelPreview()
        honbakoHidePanelClue()
        let generation = controls.panelGeneration
        let previous = controls.panelTask
        controls.panelStepsWaiting += 1
        controls.panelTask = Task { [weak self] in
            await previous?.value
            if let self, controls.panelGeneration == generation { controls.panelStepsWaiting = max(0, controls.panelStepsWaiting - 1) }
            guard let self, panelStepIsCurrent(generation) else { return }
            if let shown = controls.panelShownAt { try? await Task.sleep(until: shown + Self.panelStepPace, clock: .continuous) }
            guard panelStepIsCurrent(generation) else { return }
            guard let target = panelTarget else { return }
            guard let layout = await layout(for: target.page), panelStepIsCurrent(generation) else { return }
            let backdrop = await backdrop(for: target.page)
            guard panelStepIsCurrent(generation), panelTarget?.zoom === target.zoom else { return }
            let continues = controls.panelZoom === target.zoom && target.zoom.isPanelFitted
                && controls.panelPageKey == target.page.honbakoPanelKey
            var cursor = continues ? controls.panelCursor ?? HonbakoPanelCursor(panels: layout.panels)
                : HonbakoPanelCursor(panels: layout.panels)
            let step = forward ? cursor.stepForward() : cursor.stepBack()
            switch step {
            case .panel, .wholePage:
                cursor.apply(step)
                show(cursor, of: layout, on: target, backdrop: backdrop, generation: generation, animated: true)
            case .nextPage, .previousPage:
                await turnPage(forward: step == .nextPage, from: target, generation: generation)
            }
        }
    }

    private func panelStepIsCurrent(_ generation: Int) -> Bool {
        !Task.isCancelled && controls.panelGeneration == generation
    }

    func honbakoResetPanelFlow(endingFit: Bool = true, animated: Bool = true) {
        HonbakoPanelImages.log.debug("reset")
        controls.panelGeneration &+= 1
        controls.panelStepsWaiting = 0
        controls.panelTask?.cancel()
        controls.panelTask = nil
        controls.panelLandingPending = false
        controls.panelTurnInFlight = false
        clearPanelState(endingFit: endingFit, animated: animated)
    }

    private static let panelLeavingDuration: TimeInterval = 0.4
    private static let panelStepPace: Duration = .milliseconds(200)

    @discardableResult private func clearPanelState(endingFit: Bool, animated: Bool) -> TimeInterval {
        let zoom = controls.panelZoom
        controls.panelSharpening?.cancel()
        controls.panelCursor = nil
        controls.panelZoom = nil
        controls.panelPageKey = nil
        if let page = zoom?.zoomView as? ReaderPageView {
            page.honbakoClearCrispPanel()
            page.honbakoClearFocus(animated: animated)
        }
        guard endingFit, let zoom, zoom.isPanelFitted else { return 0 }
        return zoom.endPanelFit(animated: animated && zoom.window != nil, duration: Self.panelLeavingDuration)
    }

    func honbakoPanelScreenChanged() {
        guard controls.panelsOn, let paged = book else { return }
        let waits = !honbakoOffersPanels, place = controls.panelPlace
        guard waits != controls.panelsWait else { return }
        controls.panelsWait = waits
        honbakoResetPanelFlow(animated: false)
        controls.panelPlace = place
        guard !waits else { return }
        let generation = controls.panelGeneration
        controls.panelTask = Task { [weak self, weak paged] in
            guard let self, let paged else { return }
            await landOnPanel(in: paged, leaving: nil, forward: true, generation: generation)
        }
    }

    func honbakoPanelTurnBegan() {
        guard !controls.panelOwnTurn, controls.panelTask != nil || controls.panelZoom != nil else { return }
        honbakoResetPanelFlow()
    }

    func honbakoPanelPagesChanged() {
        guard honbakoPanelsAreOn, !controls.panelOwnTurn else { return }
        if controls.panelLandingPending {
            controls.panelLandingPending = false
            return
        }
        honbakoResetPanelFlow()
        guard !honbakoIsPreparingOpening, !honbakoIsClosing, let paged = book else { return }
        let generation = controls.panelGeneration
        controls.panelTask = Task { [weak self, weak paged] in
            guard let self, let paged else { return }
            await landOnPanel(in: paged, leaving: nil, forward: true, generation: generation)
        }
    }

    private func layout(for page: ReaderPageView) async -> HonbakoPanelLayout? {
        guard let key = page.honbakoPanelKey, let image = page.imageView.image?.cgImage else { return nil }
        return await HonbakoPanelLayoutCache.shared.layout(for: key, image: image, rightToLeft: readsRightToLeft)
    }

    private func findPanelsAhead() {
        guard let page = book?.honbakoPageAhead, page.honbakoPanelKey != nil else { return }
        Task { [weak self] in
            _ = await self?.layout(for: page)
            _ = await self?.backdrop(for: page)
        }
    }

    private func backdrop(for page: ReaderPageView) async -> CGImage? {
        guard !UIAccessibility.isReduceTransparencyEnabled, let key = page.honbakoPanelKey,
              let image = page.imageView.image?.cgImage else { return nil }
        return await HonbakoPanelLayoutCache.shared.backdrop(for: key, image: image)
    }

    private func show(_ cursor: HonbakoPanelCursor, of layout: HonbakoPanelLayout, on target: (zoom: ZoomableScrollView, page: ReaderPageView),
                      backdrop: CGImage?, generation: Int, animated: Bool) {
        target.page.honbakoClearCrispPanel(animated: animated)
        controls.panelSharpening?.cancel()
        guard let index = cursor.index, layout.panels.indices.contains(index),
              let imageFrame = target.page.honbakoImageFrame else {
            clearPanelState(endingFit: true, animated: animated)
            return
        }
        let viewport = target.zoom.bounds.size
        let frame = HonbakoPanelFraming.frames(for: layout.extents, imageFrame: imageFrame, viewport: viewport,
                                               baseline: target.zoom.baselineZoomScale)[index]
        let shown = frame.shown(in: viewport)
        let duration = HonbakoPanelFraming.duration(from: target.zoom.shownContent, to: shown)
        guard target.zoom.fitPanel(shown, scale: frame.scale, animated: animated, duration: duration) else {
            clearPanelState(endingFit: true, animated: animated)
            return
        }
        controls.panelShownAt = .now
        findPanelsAhead()
        let parts = layout.parts(of: index), extent = layout.extent(of: index)
        let shownWidth = viewport.width / (frame.scale * imageFrame.width)
        controls.panelCursor = cursor
        if let key = target.page.honbakoPanelKey { controls.panelPlace = (key, extent.minY) }
        controls.panelZoom = target.zoom
        controls.panelPageKey = target.page.honbakoPanelKey
        target.zoom.onPanelFitEnded = { [weak self, weak page = target.page, weak zoom = target.zoom] in
            page?.honbakoClearCrispPanel()
            page?.honbakoClearFocus(animated: zoom?.window != nil)
            guard let self, let zoom, controls.panelZoom === zoom else { return }
            controls.panelSharpening?.cancel()
            controls.panelCursor = nil
            controls.panelZoom = nil
            controls.panelPageKey = nil
        }
        honbakoPageDidSettle?()
        target.page.honbakoFocus(on: parts, backdrop: backdrop, shownWidth: shownWidth, duration: animated ? duration : 0)
        let announcement = String(format: NSLocalizedString("reader.panelPosition", comment: ""), index + 1, cursor.panels.count)
        UIAccessibility.post(notification: .announcement, argument: announcement)
        #if DEBUG
        HonbakoPanelFrameProbe.watch(seconds: duration + 0.1, label: "panel \(index + 1)/\(cursor.panels.count)"
            + (UIAccessibility.isReduceMotionEnabled ? " reduce-motion" : "")
            + (backdrop == nil ? " dim-only" : ""))
        #endif
        let sharpness = frame.scale * view.traitCollection.displayScale
        let pixels = CGSize(width: extent.width * imageFrame.width * sharpness, height: extent.height * imageFrame.height * sharpness)
        guard let shown = target.page.imageView.image?.cgImage else { return }
        let file = target.page.honbakoSourceFile
        let page = target.page
        controls.panelSharpening = Task { [weak self] in
            let sharpens = HonbakoSharperPictures.isOn && HonbakoSharperPictures.hasPower
            let work = Task.detached(priority: .userInitiated) { () -> (image: CGImage, unitRect: CGRect)? in
                guard !Task.isCancelled else { return nil }
                let source = HonbakoPanelImages.sourceImage(file: file, shown: shown)
                if sharpens, let sharper = await HonbakoPanelImages.sharperPanel(extent, of: source, targetPixels: pixels) { return sharper }
                guard !Task.isCancelled else { return nil }
                return HonbakoPanelImages.crispPanel(extent, of: source, targetPixels: pixels)
            }
            let crisp = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self, let crisp, controls.panelGeneration == generation, controls.panelZoom === target.zoom,
                  controls.panelCursor == cursor, page.imageView.image?.cgImage === shown else { return }
            page.honbakoShowCrispPanel(crisp.image, panel: crisp.unitRect, parts: parts, shownWidth: shownWidth)
        }
    }

    private func turnPage(forward: Bool, from origin: (zoom: ZoomableScrollView, page: ReaderPageView),
                          generation: Int) async {
        guard let paged = book else { return }
        let glides = origin.zoom.isPanelFitted && !UIAccessibility.isReduceMotionEnabled && origin.zoom.window != nil
        let leaving = clearPanelState(endingFit: true, animated: glides)
        if glides {
            controls.panelTurnInFlight = true
            await origin.zoom.panelGlideEnds(after: leaving)
            guard panelStepIsCurrent(generation), reader === paged else { return }
        }
        let before = paged.pager?.viewControllers?.first
        let goesLeft = forward == readsRightToLeft
        controls.panelTurnInFlight = true
        defer { if controls.panelGeneration == generation { controls.panelTurnInFlight = false } }
        controls.panelOwnTurn = true
        if goesLeft { turnLeft() } else { turnRight() }
        controls.panelOwnTurn = false
        let moved = paged.pager?.viewControllers?.first !== before
        guard paged.turning || moved else {
            HonbakoPanelImages.log.info("turn: nothing turned")
            return
        }
        controls.panelLandingPending = paged.turning
        weak var pagerView = paged.pager?.view
        let pagerWasEnabled = pagerView?.isUserInteractionEnabled ?? true
        if paged.turning { pagerView?.isUserInteractionEnabled = false }
        func releasePager() { if let pagerView, !pagerView.isUserInteractionEnabled { pagerView.isUserInteractionEnabled = pagerWasEnabled } }
        defer {
            releasePager()
            if controls.panelGeneration == generation { controls.panelLandingPending = false }
        }
        await landOnPanel(in: paged, leaving: (before, origin.zoom), forward: forward, generation: generation, landed: releasePager)
    }

    private func landOnPanel(in paged: ReaderPagedViewController, leaving: (page: UIViewController?, zoom: ZoomableScrollView)?,
                             forward: Bool, generation: Int, landed: () -> Void = {}) async {
        let deadline = ContinuousClock.now + .seconds(leaving == nil ? 8 : 3)
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(60))
            guard panelStepIsCurrent(generation), reader === paged else {
                HonbakoPanelImages.log.info("turn: landing retired")
                return
            }
            guard !paged.turning, paged.isStill else { continue }
            landed()
            if let leaving {
                guard paged.pager?.viewControllers?.first !== leaving.page,
                      paged.zoomTarget is ZoomableScrollView else {
                    HonbakoPanelImages.log.info("turn: no page to land on")
                    return
                }
            }
            guard let target = panelTarget, target.zoom !== leaving?.zoom, target.zoom.window != nil else { continue }
            guard let layout = await layout(for: target.page), panelStepIsCurrent(generation) else { return }
            let backdrop = await backdrop(for: target.page)
            let place = leaving == nil ? controls.panelPlace.flatMap { $0.key == target.page.honbakoPanelKey ? $0.down : nil } : nil
            let reached = place.flatMap { down in layout.panels.firstIndex { $0.maxY > down + 0.05 } }
            let cursor = reached.map { HonbakoPanelCursor(panels: layout.panels, index: $0) } ?? HonbakoPanelCursor.landing(on: layout.panels, forward: forward)
            HonbakoPanelImages.log.info("landing on \(layout.panels.count) panels")
            guard cursor.currentPanel != nil else { return }
            if controls.panelStepsWaiting == 0 { try? await Task.sleep(for: .milliseconds(180)) }
            guard panelStepIsCurrent(generation), target.zoom.window != nil, panelTarget?.zoom === target.zoom else { return }
            show(cursor, of: layout, on: target, backdrop: backdrop, generation: generation, animated: true)
            return
        }
        HonbakoPanelImages.log.info("landing timed out")
    }
}

#if DEBUG
@MainActor
final class HonbakoPanelFrameProbe: NSObject {
    private static var current: HonbakoPanelFrameProbe?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var end: CFTimeInterval = 0
    private var frames = 0, holds = 0
    private var longest: CFTimeInterval = 0
    private var label = ""

    static func watch(seconds: CFTimeInterval, label: String) {
        current?.finish()
        let probe = HonbakoPanelFrameProbe()
        probe.label = label
        probe.end = CACurrentMediaTime() + seconds
        let link = CADisplayLink(target: probe, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        probe.link = link
        current = probe
    }

    @objc private func tick(_ link: CADisplayLink) {
        if last > 0 {
            let interval = link.timestamp - last
            let expected = max(link.targetTimestamp - link.timestamp, 1.0 / 120)
            frames += 1
            longest = max(longest, interval)
            if interval > expected * 1.5 { holds += 1 }
        }
        last = link.timestamp
        if link.timestamp >= end { finish() }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        HonbakoPanelImages.log.info("frames \(self.label): \(self.frames) frames, \(self.holds) holds, longest \(Int(self.longest * 1000)) ms")
        if Self.current === self { Self.current = nil }
    }
}
#endif
