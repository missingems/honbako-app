@testable import Honbako
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoBookReturnVisibilityTests {
    @Test("A completed opening keeps the library slot empty while its reader owns the book")
    func completedOpeningKeepsSourceHidden() async throws {
        try await verifySourceLifetime(opening: true, completes: true)
    }

    @Test("Cancelling swipe-back keeps the source hidden behind the restored reader")
    func cancelledCloseKeepsSourceHidden() async throws {
        try await verifySourceLifetime(opening: false, completes: false)
    }

    @Test("A cancelled opening restores its library cover")
    func cancelledOpeningRestoresSource() async throws {
        try await verifySourceLifetime(opening: true, completes: false)
    }

    @Test("A completed close reveals its cover only once the closed hero reaches the new receiving slot")
    func completedCloseRevealsOnlyAtHandoff() async throws {
        try await verifySourceLifetime(opening: false, completes: true)
    }

    @Test("An opening cancelled in the middle of its riffle closes from the pose on screen and lands on its slot")
    func cancelledMidRiffle() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 450, height: 800))
        host.view.addSubview(container)
        let context = ReturnVisibilityContext(container: container)
        let hovering = CGRect(x: 120, y: 200, width: 204, height: 300)
        let slot = CGRect(x: 240, y: 400, width: 100, height: 150)
        let transition = HonbakoBookTransition(coverImage: nil,
            sourceFrameProvider: { _ in hovering }, gridSourceFrameProvider: { _ in slot },
            readerSurface: { context.to.view }, paired: { false }, sourceView: { nil })
        transition.readingFraction = { 1 }
        var cancelled = false
        transition.openingCancelled = { cancelled = true }
        let animator = HonbakoBookOpeningAnimator(opening: true, book: transition)
        animator.begin(context, interactive: false)
        let stage = try #require(container.subviews.compactMap { $0 as? HonbakoBookRiffleStageView }.first)
        #expect(stage.choreography.leafCount == HonbakoBookOpeningChoreography.mostLeaves(paired: false))

        func frameDistance(_ a: CGRect, _ b: CGRect) -> CGFloat {
            max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY))
        }
        let riffling = ContinuousClock.now + .seconds(3)
        while (stage.completedProgress ?? 0) < 0.45, context.completed == nil, ContinuousClock.now < riffling {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(context.completed == nil, "The opening is still under way")
        let openness = try #require(stage.completedOpenness)
        #expect(openness == 1, "A clock frame is the whole of its own pose")
        let before = try #require(stage.completedPaperFrame)
        let cancel = try #require(stage.accessibilityCustomActions?.first)
        #expect(cancel.actionHandler?(cancel) == true)

        var previous = before
        var largestStep: CGFloat = 0
        var firstStep: CGFloat?
        var lastOpenness = openness
        let deadline = ContinuousClock.now + .seconds(4)
        while context.completed == nil, ContinuousClock.now < deadline {
            if let frame = stage.completedPaperFrame, frame != previous {
                let step = frameDistance(frame, previous)
                if firstStep == nil { firstStep = step }
                largestStep = max(largestStep, step)
                previous = frame
            }
            if let now = stage.completedOpenness {
                #expect(now <= lastOpenness + 0.0001, "A cancelled cover only closes")
                lastOpenness = now
            }
            try await Task.sleep(for: .milliseconds(4))
        }
        #expect(context.completed == false)
        #expect(cancelled)
        #expect(stage.superview == nil)
        #expect((firstStep ?? 0) < 12, "Cancelling continues from the paper on screen: first step \(firstStep ?? -1)")
        #expect(largestStep < 90, "The paper never jumps on its way back: \(largestStep)")
        #expect(stage.completedProgress == 0)
        #expect(stage.completedSourceFrame == slot)
        #expect(stage.completedPaperFrame.map { abs($0.minX - slot.minX) < 0.5 && abs($0.height - slot.height) < 0.5 } == true)
    }

    private func verifySourceLifetime(opening: Bool, completes: Bool) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 450, height: 800))
        host.view.addSubview(container)
        let context = ReturnVisibilityContext(container: container)
        let oldSlot = CGRect(x: 20, y: 40, width: 100, height: 150)
        let newSlot = CGRect(x: 240, y: 400, width: 100, height: 150)
        let receiver = UIView(frame: newSlot)
        receiver.backgroundColor = .purple
        receiver.isHidden = true
        context.to.view.addSubview(receiver)
        let transition = HonbakoBookTransition(coverImage: nil,
            sourceFrameProvider: { _ in oldSlot }, gridSourceFrameProvider: { _ in newSlot },
            readerSurface: { opening ? context.to.view : context.from.view },
            paired: { false }, sourceView: { receiver })
        var hero: (any HonbakoBookOpeningStage)?
        var earlyReveal = false
        var handoffCount = 0
        transition.sourceVisibility = { hidden in
            if !hidden, !opening, completes, context.completed == nil, handoffCount == 0 {
                earlyReveal = true
            }
            receiver.isHidden = hidden
        }
        transition.revealSourceForHandoff = {
            #expect(hero?.superview === container)
            #expect(hero?.completedProgress == 0)
            #expect(hero?.completedSourceFrame == newSlot)
            handoffCount += 1
            receiver.isHidden = false
        }
        let animator = HonbakoBookOpeningAnimator(opening: opening, book: transition)
        animator.begin(context, interactive: !opening)
        hero = container.subviews.compactMap { $0 as? any HonbakoBookOpeningStage }.first
        #expect(opening ? hero is HonbakoBookRiffleStageView : hero is HonbakoBookStageView)
        if opening, !completes {
            let stage = try #require(hero)
            let cancel = try #require(stage.accessibilityCustomActions?.first)
            #expect(cancel.actionHandler?(cancel) == true)
        } else if !opening {
            animator.updateInteractive(fraction: completes ? 0.8 : 0.25)
            animator.endInteractive(completing: completes, velocity: 0)
        }
        let deadline = ContinuousClock.now + .seconds(4)
        while context.completed == nil, ContinuousClock.now < deadline {
            if !opening, completes, let progress = hero?.completedProgress, progress > 0.002 {
                #expect(receiver.isHidden, "The receiving cover must not duplicate a moving hero")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(context.completed == completes)
        #expect(receiver.isHidden == (opening == completes),
                "The reader owns one visible edition until a completed close or cancelled opening returns it")
        #expect(!earlyReveal)
        #expect(handoffCount == (!opening && completes ? 1 : 0))
    }
}

@MainActor
private final class ReturnVisibilityContext: NSObject, UIViewControllerContextTransitioning {
    let containerView: UIView
    let from = UIViewController()
    let to = UIViewController()
    var completed: Bool?
    var isAnimated: Bool { true }
    var isInteractive: Bool { true }
    var transitionWasCancelled: Bool { false }
    var presentationStyle: UIModalPresentationStyle { .fullScreen }
    var targetTransform: CGAffineTransform { .identity }

    init(container: UIView) {
        containerView = container
        super.init()
        from.view.backgroundColor = .white
        to.view.backgroundColor = .systemBackground
        container.addSubview(from.view)
        from.view.frame = container.bounds
    }

    func updateInteractiveTransition(_ percentComplete: CGFloat) {}
    func finishInteractiveTransition() {}
    func cancelInteractiveTransition() {}
    func pauseInteractiveTransition() {}
    func completeTransition(_ didComplete: Bool) { completed = didComplete }
    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { key == .from ? from : to }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { key == .from ? from.view : to.view }
    func initialFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
    func finalFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
}
