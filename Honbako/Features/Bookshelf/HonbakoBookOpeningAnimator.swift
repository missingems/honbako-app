import UIKit
#if DEBUG
import os
#endif

final class HonbakoBookOpeningAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let opening: Bool
    private let book: HonbakoBookTransition
    private var context: UIViewControllerContextTransitioning?
    private var stage: (any HonbakoBookOpeningStage)?
    private var followsLoadingStage = false
    private var print: (image: UIImage, paper: UIColor)?
    private var choreographed: (any HonbakoBookChoreographedStage)? {
        opening && !isCancellingOpening ? stage as? any HonbakoBookChoreographedStage : nil
    }
    private var paper: UIView?
    private let backdrop = UIView()
    private let returnDimming = UIView()
    private var clock: CADisplayLink?
    private var lastAnimationTimestamp: CFTimeInterval?
    private var animationTime: TimeInterval = 0
    private var runFrom: CGFloat = 0
    private var runTo: CGFloat = 1
    private var runVelocity: CGFloat = 0
    private var swipe: CGFloat = 0
    private var displayedSwipe: CGFloat = 0
    private var interactive = false
    private var interactiveOutcome: Bool?
    private var settling = false
    private var frameSize = CGSize.zero
    private var originalCenter = CGPoint.zero
    private var trailingFrames = 0
    private var finished = false
    private var sourceHidden = false
    private var lastCompletedStageFrames = 0
    private var lastStageCompletionTime: CFTimeInterval = 0
    private var observer: NSObjectProtocol?
    private var outsideTap: UITapGestureRecognizer?
    private var isCancellingOpening = false
    private var cancellationHoverFrame: CGRect?
    private var cancellationPaperFrame: CGRect?
    private var cancellationOpenness: CGFloat = 1
    private var cancellationCover: UIView?
    private var returnSourceFrame: CGRect?
    private var returnTarget: CGRect?
    private var returnOrigin: CGRect?
    private var returnOriginVelocity: [CGFloat] = [0, 0, 0, 0]
    private var stageOpacity: CGFloat = 1
    private var barsWait = false
    private var returnAnchorSample: CGRect?
    private var returnAnchorStableFrames = 0
    private var returnAnchorWaitFrames = 0
    private var pairedPaper = false
    private var rightToLeftPaper = false
    private var returnPreparation: Task<Void, Never>?
    private var returnPrepared = true
    private var returnPreparationStarted: CFTimeInterval = 0
    private static let returnPreparationLimit: CFTimeInterval = 3.5
    private var returnDestinationVisible = true
    private var returnSourceRevealed = false
    private var returnHandoffFrames = 0
    #if DEBUG
    private var cadence = (frames: 0, longest: 0.0, late: 0, previous: 0.0)
    #endif

    init(opening: Bool, book: HonbakoBookTransition) { self.opening = opening; self.book = book }

    enum Stage: Equatable { case none, riffle, flat, thick }

    static func stage(opening: Bool, reduceMotion: Bool, hasPrint: Bool, thick: Bool) -> Stage {
        guard !reduceMotion, hasPrint else { return .none }
        if opening { return .riffle }
        return thick ? .thick : .flat
    }
    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        if UIAccessibility.isReduceMotionEnabled { return HonbakoMotion.Book.reducedDuration }
        return opening ? book.openingChoreography.duration : HonbakoMotion.Book.settleDuration(closing: true)
    }

    func animateTransition(using context: UIViewControllerContextTransitioning) { begin(context, interactive: false) }

    func begin(_ context: UIViewControllerContextTransitioning, interactive: Bool) {
        #if DEBUG
        if opening, let busy = HonbakoBookOpeningDebug.busy { Thread.sleep(forTimeInterval: busy) }
        #endif
        let mappedFrom = context.view(forKey: .from)
        let mappedTo = context.view(forKey: .to)
        guard let from = mappedFrom ?? context.viewController(forKey: .from)?.view,
              let to = mappedTo ?? context.viewController(forKey: .to)?.view,
              let destination = context.viewController(forKey: .to) else {
            context.completeTransition(false); book.didFinishTransition(); return
        }
        self.context = context; self.interactive = interactive
        if !opening { book.closingBegan() }
        barsWait = !opening && !interactive && !UIAccessibility.isReduceMotionEnabled
            && book.readerSurface().map(book.hasSpreadImage) == true
        if !barsWait { book.chromeTransition(true) }
        let container = context.containerView
        let retainsPresenter = context.presentationStyle == .overFullScreen
            || (opening ? mappedFrom == nil : mappedTo == nil)
        if opening {
            container.addSubview(to)
        } else if !retainsPresenter {
            container.insertSubview(to, belowSubview: from)
        }
        if opening || !retainsPresenter {
            to.frame = context.finalFrame(for: destination)
            if to.frame.isEmpty { to.frame = container.bounds }
        }
        if opening || !retainsPresenter {
            #if DEBUG
            HonbakoBookOpeningFrameLog.shared.measure("layout") { to.layoutIfNeeded() }
            #else
            to.layoutIfNeeded()
            #endif
        }
        let moving = opening ? to : from
        paper = moving; originalCenter = moving.center; frameSize = container.bounds.size
        backdrop.frame = container.bounds; backdrop.backgroundColor = .white
        backdrop.alpha = 0
        container.insertSubview(backdrop, belowSubview: moving)
        if !opening {
            returnDimming.frame = container.bounds
            returnDimming.backgroundColor = .black
            returnDimming.alpha = 0
            container.insertSubview(returnDimming, belowSubview: backdrop)
        }
        let surface = book.readerSurface() ?? moving
        if UIAccessibility.isReduceMotionEnabled { backdrop.backgroundColor = Self.readerBackground(of: surface) }
        #if DEBUG
        let image = HonbakoBookOpeningFrameLog.shared.measure("print") {
            UIAccessibility.isReduceMotionEnabled ? nil : book.spreadImage(for: surface)
        }
        #else
        let image = UIAccessibility.isReduceMotionEnabled ? nil : book.spreadImage(for: surface)
        #endif
        if let image { print = (image, Self.readerBackground(of: surface)) }
        pairedPaper = book.paired()
        rightToLeftPaper = book.readsRightToLeft()
        let centeredClose = !opening && book.closesAtCenter
        if let image {
            switch Self.stage(opening: opening, reduceMotion: UIAccessibility.isReduceMotionEnabled, hasPrint: true,
                              thick: book.opensThickBook) {
            case .riffle:
                let paper = Self.readerBackground(of: surface)
                if let lying = book.beginOpening(paper: paper) {
                    let next = book.openingChoreography
                    let now = book.openingStart.map { CACurrentMediaTime() - $0 } ?? 0
                    let agreed = lying.agreement(with: next, from: now)
                    let keepsPrint = lying.hasSpread && (!lying.choreography.leavesWait || lying.holdsReaderPrint)
                    let printChanged = keepsPrint && lying.holdsReaderPrint && lying.readerPrint.map { $0 !== image } == true
                    lying.follow(next)
                    if !keepsPrint {
                        lying.supply(spread: image)
                        lying.supply(pages: (book.earlierPages?() ?? nil) ?? [])
                    } else if printChanged {
                        lying.supply(spread: image)
                    }
                    lying.readerPrint = nil
                    lying.frame = container.bounds
                    lying.isAccessibilityElement = true
                    lying.accessibilityIdentifier = "Honbako.Book.OpeningStage"
                    stage = lying
                    followsLoadingStage = true
                    let source = book.sourceFrame(in: container)
                    let follows = lying.isPlaying && agreed > now + 0.012
                    if !follows { lying.stopPlaying() }
                    if let start = book.openingStart {
                        let from = follows ? agreed : now + 0.03
                        if next.duration - from > 0.1, !follows || agreed < lying.playsUntil || lying.playsUntil < next.settled {
                            let followed = lying.goOn(next, from: from, zero: start, after: follows, source: source)
                            if followed != next { book.adoptOpening(followed) }
                        }
                    }
                    if let start = book.openingStart {
                        _ = lying.draw(clock: CGFloat((CACurrentMediaTime() - start + 1.0 / 60) / lying.choreography.duration),
                                       source: source)
                    }
                } else {
                    stage = HonbakoBookRiffleStageView(frame: container.bounds, cover: book.coverImage, spread: image,
                        title: book.bookTitle, paired: pairedPaper, rightToLeft: rightToLeftPaper,
                        choreography: book.openingChoreography, paper: paper, soft: book.hasSoftCover)
                    (stage as? HonbakoBookRiffleStageView)?.supply(pages: (book.earlierPages?() ?? nil) ?? [], animated: false)
                }
            case .thick:
                stage = HonbakoThickBookStageView(frame: container.bounds, cover: book.coverImage, spread: image,
                    paired: pairedPaper, rightToLeft: rightToLeftPaper, centeredClose: centeredClose, paper: Self.plainPaper(of: surface))
            case .flat:
                stage = try? HonbakoBookStageView(frame: container.bounds, cover: book.coverImage, spread: image, paired: pairedPaper,
                    rightToLeft: rightToLeftPaper, closedPose: book.closedPose, centeredClose: centeredClose, paper: Self.plainPaper(of: surface))
            case .none: break
            }
        }
        if let stage {
            if !followsLoadingStage { stage.alpha = 0 }
            container.addSubview(stage)
        }
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.mark(followsLoadingStage ? "began, same book" : "began, new book")
        #endif
        if !opening {
            let guess = book.returnGuessFrame(in: container)
            returnTarget = guess
            returnOrigin = guess
            if let prepare = book.prepareReturn {
                returnPrepared = false
                returnPreparationStarted = CACurrentMediaTime()
                returnPreparation = Task { @MainActor [weak self] in
                    #if DEBUG
                    let interval = HonbakoMotionSignpost.begin("BookReturnPreparation")
                    defer { HonbakoMotionSignpost.end("BookReturnPreparation", interval) }
                    #endif
                    await prepare()
                    guard !Task.isCancelled, let self, !finished else { return }
                    returnPrepared = true
                }
            }
        }
        if opening {
            stage?.accessibilityCustomActions = [UIAccessibilityCustomAction(name: String(localized: "Cancel opening")) { [weak self] _ in
                guard let self, !self.finished, !self.isCancellingOpening else { return false }
                self.beginOpeningCancellation()
                return true
            }]
            let tap = UITapGestureRecognizer(target: self, action: #selector(cancelOpeningFromTap(_:)))
            container.addGestureRecognizer(tap)
            outsideTap = tap
        }
        lastStageCompletionTime = CACurrentMediaTime()
        swipe = opening ? 0 : 1
        runFrom = interactive ? 0 : swipe
        runTo = opening ? 1 : 0
        settling = !interactive
        if opening { moving.alpha = 0 }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.finish(completed: self.completesWhenCutShort)
            }
        }
        let link = CADisplayLink.following(container, target: self, selector: #selector(tick(_:)))
        let displayMaximum = container.window?.windowScene?.screen.maximumFramesPerSecond ?? 60
        let maximum = ProcessInfo.processInfo.isLowPowerModeEnabled ? min(60, displayMaximum) : displayMaximum
        link.preferredFrameRateRange = ReaderPageTurnCadence.preferredRange(maximumFramesPerSecond: maximum)
        link.add(to: .main, forMode: .common); clock = link
        if interactive { swipe = book.interactiveFraction; settling = false }
    }

    func updateInteractive(fraction: CGFloat) {
        guard interactive, !settling else { return }
        swipe = min(1, max(0, fraction))
        context?.updateInteractiveTransition(swipe)
    }

    private var completesWhenCutShort: Bool {
        if opening { return !isCancellingOpening }
        return interactive ? settling && runTo == 1 : true
    }

    func endInteractive(completing: Bool, velocity: CGFloat) {
        guard interactive, !settling else { return }
        runFrom = displayedSwipe; swipe = displayedSwipe
        runTo = completing ? 1 : 0; runVelocity = velocity
        lastAnimationTimestamp = nil; animationTime = 0; settling = true
        reportInteractiveOutcome(completing)
    }

    private func reportInteractiveOutcome(_ completed: Bool) {
        guard interactive, interactiveOutcome == nil, let context else { return }
        interactiveOutcome = completed
        if completed { context.finishInteractiveTransition() }
        else { context.cancelInteractiveTransition() }
    }

    @objc private func cancelOpeningFromTap(_ gesture: UITapGestureRecognizer) {
        guard let context, opening, !finished, !isCancellingOpening else { return }
        let container = context.containerView
        let point = gesture.location(in: container)
        let visibleSource = stage?.completedSourceFrame ?? book.sourceFrame(in: container)
        if let stage, stage.completedFrames >= 2 {
            guard !stage.containsBook(at: point) else { return }
        } else {
            guard !visibleSource.contains(point) else { return }
        }
        beginOpeningCancellation()
    }

    private func beginOpeningCancellation() {
        guard let context, opening, !finished, !isCancellingOpening else { return }
        let container = context.containerView
        let riffle = stage as? any HonbakoBookChoreographedStage
        if book.openingStart != nil, let stage, stage.completedFrames < 2 { return }
        let visibleProgress = riffle?.completedOpenness ?? stage?.completedProgress ?? 0
        let visibleSource = stage?.completedSourceFrame ?? book.sourceFrame(in: container)
        if stage == nil || (stage?.completedFrames ?? 0) < 2 {
            let cover = HonbakoScaledSnapshotView(source: book.sourceView())
            cover.frame = visibleSource
            cover.isUserInteractionEnabled = false
            container.addSubview(cover)
            cancellationCover = cover
            stage?.removeFromSuperview()
            stage = nil
        }
        isCancellingOpening = true
        let guess = book.returnGuessFrame(in: container)
        returnTarget = guess
        returnOrigin = guess
        cancellationHoverFrame = visibleSource
        cancellationPaperFrame = riffle?.completedPaperFrame
            ?? HonbakoBookMotion.paperFrame(source: visibleSource, destination: container.bounds,
                paired: pairedPaper, rightToLeft: rightToLeftPaper, progress: visibleProgress)
        cancellationOpenness = visibleProgress
        runFrom = 1
        runTo = 0
        runVelocity = 0
        swipe = runFrom
        animationTime = 0
        lastAnimationTimestamp = nil
        trailingFrames = 0
        settling = true
        returnDimming.frame = container.bounds
        returnDimming.backgroundColor = .black
        returnDimming.alpha = 0.68
        container.insertSubview(returnDimming, belowSubview: backdrop)
        book.sourceVisibility(true)
        sourceHidden = true
        book.openingCancellationBegan()
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let context, !finished else { return }
        #if DEBUG
        if cadence.previous > 0 {
            let interval = link.timestamp - cadence.previous
            cadence.longest = max(cadence.longest, interval)
            if interval > link.duration * 1.5 { cadence.late += 1 }
        }
        cadence.previous = link.timestamp
        cadence.frames += 1
        if !opening {
            ReaderSpreadDebugLog.note(String(format: "CLOSE frame %d swipe %.3f drawn %d", cadence.frames, swipe,
                                             stage?.completedFrames ?? -1))
        }
        #endif
        guard context.containerView.bounds.size == frameSize else {
            finish(completed: completesWhenCutShort); return
        }
        if let stage {
            if stage.completedFrames != lastCompletedStageFrames {
                lastCompletedStageFrames = stage.completedFrames
                lastStageCompletionTime = link.targetTimestamp
            }
            if link.targetTimestamp - lastStageCompletionTime > 10 {
                stage.removeFromSuperview(); self.stage = nil
            }
        }
        let ready = stage == nil || (stage?.completedFrames ?? 0) >= 2
        if !returnPrepared, link.targetTimestamp - returnPreparationStarted >= Self.returnPreparationLimit {
            returnPreparation?.cancel()
            returnPreparation = nil
            returnPrepared = true
        }
        if !opening || isCancellingOpening { measureReturnSlot(ready: ready) }
        followReturnSlot(delta: link.targetTimestamp - link.timestamp)
        advanceAnimation(link, ready: ready)
    }

    private func measureReturnSlot(ready: Bool) {
        guard returnPrepared, returnSourceFrame == nil, let context else { return }
        let container = context.containerView
        if returnAnchorWaitFrames == 0 {
            let library = context.view(forKey: opening ? .from : .to)
                ?? context.viewController(forKey: opening ? .from : .to)?.view
            #if DEBUG
            let interval = HonbakoMotionSignpost.begin("BookReturnLibraryLayout")
            #endif
            library?.layoutIfNeeded()
            #if DEBUG
            HonbakoMotionSignpost.end("BookReturnLibraryLayout", interval)
            #endif
        }
        returnAnchorWaitFrames += 1
        guard let measured = book.resolvedGridSourceFrame(in: container) else {
            guard ready, returnAnchorWaitFrames >= 30 else { return }
            let centre = book.hoveringFrame(in: container)
            returnSourceFrame = centre
            returnTarget = centre
            returnDestinationVisible = false
            return
        }
        if let previous = returnAnchorSample,
           abs(previous.minX - measured.minX) < 0.25, abs(previous.minY - measured.minY) < 0.25,
           abs(previous.width - measured.width) < 0.25, abs(previous.height - measured.height) < 0.25 {
            returnAnchorStableFrames += 1
        } else { returnAnchorStableFrames = 0 }
        returnAnchorSample = measured
        returnTarget = measured
        if ready, returnAnchorStableFrames >= 2 || returnAnchorWaitFrames >= 24 {
            returnSourceFrame = measured
        }
    }

    private func followReturnSlot(delta: TimeInterval) {
        guard let target = returnTarget else { return }
        guard var origin = returnOrigin, !UIAccessibility.isReduceMotionEnabled else {
            returnOrigin = target; returnOriginVelocity = [0, 0, 0, 0]; return
        }
        guard origin != target else { return }
        let time = min(1.0 / 30, max(0, delta))
        let omega = HonbakoMotion.Book.omega * HonbakoMotion.Book.closingRate
        var values = [origin.minX, origin.minY, origin.width, origin.height]
        let goals = [target.minX, target.minY, target.width, target.height]
        for index in values.indices {
            HonbakoBookMotion.follow(&values[index], velocity: &returnOriginVelocity[index],
                                     toward: goals[index], omega: omega, time: time)
        }
        origin = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        let resting = zip(values, goals).allSatisfy { abs($0 - $1) < 0.25 }
            && returnOriginVelocity.allSatisfy { abs($0) < 2 }
        if resting { origin = target; returnOriginVelocity = [0, 0, 0, 0] }
        returnOrigin = origin
    }

    private var returnFlightLanded: Bool {
        guard let returnSourceFrame else { return false }
        return returnOrigin == nil || returnOrigin == returnSourceFrame
    }

    private func advanceAnimation(_ link: CADisplayLink, ready: Bool) {
        guard let context else { return }
        if ready, !sourceHidden, !returnSourceRevealed { book.sourceVisibility(true); sourceHidden = true }
        let headsForShelf = !opening && (interactive ? runTo == 1 : true)
        let holdsForShelf = UIAccessibility.isReduceMotionEnabled && settling && headsForShelf
            && returnSourceFrame == nil
        if holdsForShelf { lastAnimationTimestamp = nil }
        if ready, settling, !holdsForShelf {
            if let lastAnimationTimestamp {
                animationTime += min(1.0 / 30, max(0, link.targetTimestamp - lastAnimationTimestamp))
            } else if !opening, !interactive {
                animationTime = min(1.0 / 60, max(0, link.targetTimestamp - link.timestamp))
            }
            lastAnimationTimestamp = link.targetTimestamp
            let time = animationTime * (opening && !isCancellingOpening ? 1 : HonbakoMotion.Book.closingRate)
            if UIAccessibility.isReduceMotionEnabled {
                swipe = runFrom + (runTo - runFrom) * min(1, CGFloat(time / HonbakoMotion.Book.reducedDuration))
            } else if let choreographed {
                let elapsed = book.openingStart.map { link.targetTimestamp - $0 } ?? time
                swipe = min(1, CGFloat(max(0, elapsed) / choreographed.choreography.duration))
            } else {
                swipe = HonbakoBookMotion.spring(from: runFrom, to: runTo, velocity: runVelocity, time: time)
            }
            if abs(swipe - runTo) < HonbakoMotion.Book.restThreshold, time > 0.08 {
                swipe = runTo; trailingFrames += 1
            }
        }
        if interactive {
            if settling { displayedSwipe = swipe }
            else if ready {
                let delta = max(0, link.targetTimestamp - link.timestamp)
                let response = 1 - exp(-delta / 0.025)
                displayedSwipe += (swipe - displayedSwipe) * response
            }
        }
        let progress = interactive ? 1 - book.closingProgress(for: displayedSwipe) : min(1, max(0, swipe))
        apply(progress: progress, delta: link.targetTimestamp - link.timestamp)
        let returning = returnPose(progress: progress, in: context.containerView)
        let endOpenness = opening && !isCancellingOpening ? progress : returning.openness
        let endSource = opening && !isCancellingOpening ? book.sourceFrame(in: context.containerView)
            : returning.sourceFrame
        let renderedSource = stage?.completedSourceFrame
        let sourceMatches = renderedSource.map {
            abs($0.minX - endSource.minX) < 0.5 && abs($0.minY - endSource.minY) < 0.5
                && abs($0.width - endSource.width) < 0.5 && abs($0.height - endSource.height) < 0.5
        } == true
        let renderedEnd = stage == nil || (sourceMatches
            && stage?.completedProgress.map { abs($0 - endOpenness) < 0.002 } == true)
        if trailingFrames >= 2, renderedEnd {
            let completed = isCancellingOpening ? false : interactive ? runTo == 1 : true
            if (!opening && completed) || isCancellingOpening {
                guard returnFlightLanded else { return }
                if !returnDestinationVisible, stage != nil, stageOpacity > 0.01 { return }
            }
            if !opening, completed, returnDestinationVisible {
                if !returnSourceRevealed {
                    book.revealSourceForHandoff()
                    returnSourceRevealed = true
                    return
                }
                returnHandoffFrames += 1
                guard returnHandoffFrames >= 2 else { return }
            }
            finish(completed: completed)
        }
    }

    private func apply(progress: CGFloat, delta: TimeInterval) {
        guard let context, let paper else { return }
        let container = context.containerView
        if UIAccessibility.isReduceMotionEnabled, !isCancellingOpening {
            paper.transform = .identity; paper.center = originalCenter
            paper.alpha = progress; backdrop.alpha = progress
            return
        }
        let returning = returnPose(progress: progress, in: container)
        let source = opening && !isCancellingOpening ? book.sourceFrame(in: container) : returning.sourceFrame
        let openness = opening && !isCancellingOpening ? progress : returning.openness
        if let cancellationCover {
            cancellationCover.frame = returning.coverFrame(startingAt: cancellationHoverFrame ?? source)
            paper.alpha = 0
            backdrop.alpha = 0
            returnDimming.alpha = returning.gridDimming
            return
        }
        if let stage, stage.completedFrames < 2 {
            stage.alpha = 0; paper.alpha = opening ? 0 : 1; backdrop.alpha = 0
            if !stage.draw(progress: opening ? 0 : 1, source: source, deltaTime: delta) {
                self.stage = nil; stage.removeFromSuperview()
            }
            return
        }
        if barsWait {
            barsWait = false
            book.chromeTransition(true)
        }
        let frame = !opening && book.closesAtCenter
            ? HonbakoBookPinchPose(progress: openness, origin: source, viewport: container.bounds).coverFrame
            : opening && !isCancellingOpening
            ? HonbakoBookMotion.paperFrame(source: source, destination: container.bounds, paired: pairedPaper,
                                          rightToLeft: rightToLeftPaper, progress: openness)
            : returning.paperFrame(in: container.bounds, paired: pairedPaper, rightToLeft: rightToLeftPaper,
                                   startingAt: cancellationPaperFrame)
        if stage == nil {
            paper.transform = CGAffineTransform(scaleX: frame.width / max(1, paper.bounds.width), y: frame.height / max(1, paper.bounds.height))
            paper.center = CGPoint(x: frame.midX, y: frame.midY)
        }
        backdrop.alpha = stage == nil ? min(1, openness / 0.4) : 0
        if !opening || isCancellingOpening { returnDimming.alpha = returning.gridDimming }
        if let stage {
            paper.alpha = 0
            let opacity = returnDestinationVisible ? 1 : min(1, max(0, progress / 0.15))
            let step = CGFloat(max(0, delta) / 0.15)
            stageOpacity = UIAccessibility.isReduceMotionEnabled ? opacity
                : stageOpacity + min(step, max(-step, opacity - stageOpacity))
            stage.alpha = stageOpacity
            let drawn = choreographed?.draw(clock: progress, source: source)
                ?? stage.draw(progress: openness, source: source, paperFrame: frame, deltaTime: delta)
            #if DEBUG
            if opening, let riffle = stage as? HonbakoBookRiffleStageView {
                HonbakoBookOpeningFrameLog.shared.drew(riffle, pose: riffle.debugPose)
            }
            #endif
            if !drawn {
                self.stage = nil; stage.removeFromSuperview(); paper.alpha = progress
            }
        } else {
            paper.alpha = UIAccessibility.isReduceMotionEnabled ? progress : min(1, progress / 0.5)
        }
    }

    private func returnPose(progress: CGFloat, in container: UIView) -> HonbakoBookReturnPose {
        HonbakoBookReturnPose(progress: progress,
                              origin: returnOrigin ?? returnSourceFrame ?? book.gridSourceFrame(in: container),
                           initialOpenness: isCancellingOpening ? cancellationOpenness : 1)
    }

    private func finish(completed: Bool) {
        guard !finished, let context else { return }
        let outcome = interactive ? (interactiveOutcome ?? completed) : completed
        finished = true; clock?.invalidate(); clock = nil
        #if DEBUG
        if opening {
            let longest = String(format: "%.1f", cadence.longest * 1000)
            let frames = cadence.frames, late = cadence.late
            os.Logger(subsystem: Bundle.main.bundleIdentifier ?? "Honbako", category: "BookOpening")
                .info("Book opening: \(frames) frames, longest interval \(longest, privacy: .public) ms, \(late) late")
        } else {
            ReaderSpreadDebugLog.note(String(format: "CLOSE ended completed %d: %d frames, longest %.1f ms, %d late",
                                             outcome ? 1 : 0, cadence.frames, cadence.longest * 1000, cadence.late))
        }
        #endif
        #if DEBUG
        if opening {
            let riffle = stage as? HonbakoBookRiffleStageView
            HonbakoBookOpeningFrameLog.shared.end(reader: book.readerSurface() ?? paper,
                                                  paperFrame: riffle.flatMap { r in r.completedPaperFrame.map { r.convert($0, to: nil) } },
                                                  bookPages: riffle?.debugPageRects)
        }
        #endif
        if let print, outcome {
            book.keepLastSpread(print.image, viewport: context.containerView.bounds.size, paper: print.paper)
        }
        returnPreparation?.cancel(); returnPreparation = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }; observer = nil
        if let outsideTap { outsideTap.view?.removeGestureRecognizer(outsideTap) }; outsideTap = nil
        paper?.transform = .identity; paper?.center = originalCenter; paper?.alpha = 1
        if let paper, let container = self.context?.containerView, container.bounds.size != frameSize,
           opening ? outcome : !outcome {
            paper.frame = container.bounds
        }
        if opening, outcome, !UIAccessibility.isReduceMotionEnabled, let print = stage as? HonbakoBookRiffleStageView {
            print.isUserInteractionEnabled = false
            UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                print.alpha = 0
            } completion: { _ in print.removeFromSuperview() }
        } else {
            stage?.removeFromSuperview()
        }
        stage = nil
        cancellationCover?.removeFromSuperview(); cancellationCover = nil
        backdrop.removeFromSuperview(); returnDimming.removeFromSuperview()
        if opening, !outcome {
            paper?.removeFromSuperview()
            book.openingCancelled()
        }
        let readerRemainsOpen = opening ? outcome : !outcome
        book.sourceVisibility(readerRemainsOpen)
        book.chromeTransition(false)
        reportInteractiveOutcome(outcome)
        context.completeTransition(outcome)
        if !opening, !outcome { book.closingCancelled() }
        self.context = nil
        book.didFinishTransition()
    }

    static func readerBackground(of surface: UIView) -> UIColor {
        for view in [surface] + surface.subviews {
            guard let color = view.backgroundColor?.resolvedColor(with: view.traitCollection),
                  color.cgColor.alpha > 0.99 else { continue }
            return color
        }
        return .white
    }

    private static func plainPaper(of surface: UIView) -> UIColor {
        let paper = readerBackground(of: surface)
        return paper.cgColor.pattern == nil ? paper : .white
    }

    deinit { clock?.invalidate(); if let observer { NotificationCenter.default.removeObserver(observer) } }
}
