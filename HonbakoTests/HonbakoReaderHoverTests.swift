@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderHoverTests {
    @Test("Loading cancels only outside the cover and preserves accessible cancellation without an X")
    func loadingCancellation() {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "sumi-hover-test", key: "cancel", title: "Cancel book"))
        let loading = HonbakoReaderLoadingViewController(book: book)
        loading.loadViewIfNeeded()
        loading.view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        loading.zoomSourceView.frame = CGRect(x: 120, y: 140, width: 160, height: 260)
        loading.view.setNeedsLayout()
        loading.view.layoutIfNeeded()
        var closeCount = 0
        var retryCount = 0
        loading.closeBook = { closeCount += 1 }
        loading.retry = { retryCount += 1 }

        loading.cancelOpeningIfOutsideCover(at: CGPoint(x: 200, y: 270))
        #expect(closeCount == 0, "The cover ignores taps")
        let views = descendants(of: loading.view)
        let pill = views.first { $0.accessibilityIdentifier == "Honbako.Book.LoadingPill" }
        #expect(pill?.superview === loading.zoomSourceView)
        #expect((pill?.frame.minY ?? 0) > loading.zoomSourceView.bounds.maxY)
        #expect(!loading.zoomSourceView.clipsToBounds)
        #expect(!views.contains { $0.accessibilityIdentifier == "Honbako.Book.CoverDimming" })
        if let pill {
            let originalSize = pill.bounds.size
            loading.zoomSourceView.frame.size = CGSize(width: 220, height: 340)
            loading.zoomSourceView.layoutIfNeeded()
            #expect(pill.frame.minY == loading.zoomSourceView.bounds.maxY + 16)
            #expect(pill.frame.midX == loading.zoomSourceView.bounds.midX)
            #expect(pill.bounds.size == originalSize, "The pill stays at normal control size while the book grows")
        }
        if let pill {
            let center = pill.convert(CGPoint(x: pill.bounds.midX, y: pill.bounds.midY), to: loading.view)
            loading.cancelOpeningIfOutsideCover(at: center)
            #expect(closeCount == 1, "The loading label is outside the cover, so tapping it also cancels")
        }
        loading.cancelOpeningIfOutsideCover(at: CGPoint(x: 20, y: 20))
        #expect(closeCount == 2)
        loading.showFailure(HonbakoOpenFailure(kind: .offline))
        let buttons = descendants(of: loading.view).compactMap { $0 as? UIButton }
        #expect(buttons.allSatisfy { $0.accessibilityIdentifier != "HonbakoReader.Close" })
        buttons.first { $0.configuration?.title == "Try Again" }?.sendActions(for: .touchUpInside)
        #expect(retryCount == 1)
        #expect(closeCount == 2, "Retry must not also close the book")
        #expect(loading.view.accessibilityCustomActions?.contains { $0.name == "Cancel opening" } == true)
        #expect(loading.accessibilityPerformEscape())
        #expect(closeCount == 3)
    }

    @Test("Cancelling loading lowers the original cover into the current source frame")
    func returnToCurrentSource() async {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "sumi-hover-test", key: "return", title: "Return book"))
        let snapshot = UIGraphicsImageRenderer(size: CGSize(width: 68, height: 100)).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 68, height: 100))
        }
        let loading = HonbakoReaderLoadingViewController(book: book, snapshot: snapshot)
        loading.loadViewIfNeeded()
        loading.view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        loading.zoomSourceView.frame = CGRect(x: 120, y: 140, width: 160, height: 260)
        let destination = CGRect(x: 14, y: 26, width: 90, height: 132)
        var sourceReads = 0
        await withCheckedContinuation { continuation in
            loading.returnToSource(frame: {
                sourceReads += 1
                return destination
            }) { continuation.resume() }
        }
        #expect(sourceReads == 1)
        #expect(loading.zoomSourceView.frame == destination)
        #expect(loading.coverSnapshot() === snapshot, "Return must retain the original print without changing its brightness")
        #expect(loading.zoomSourceView.layer.animation(forKey: "Honbako.Hover") == nil)
        #expect(loading.zoomSourceView.layer.shadowOpacity == 0)
        #expect(!loading.view.isUserInteractionEnabled)
    }

    @Test("A reopened book the reader lays out otherwise is laid out again and handed over, never doubled")
    func reopenRelaysSolid() async throws {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "sumi-hover-test", key: "reopen", title: "Reopen book"))
        let snapshot = UIGraphicsImageRenderer(size: CGSize(width: 68, height: 100)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 68, height: 100))
        }
        let loading = HonbakoReaderLoadingViewController(book: book, snapshot: snapshot)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "The solid book needs the hosted app's visible scene")
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .alert + 1
        window.rootViewController = loading
        window.makeKeyAndVisible()
        defer {
            let wasKeyWindow = window.isKeyWindow
            window.isHidden = true
            window.rootViewController = nil
            if wasKeyWindow { previousKeyWindow?.makeKey() }
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(25))
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let solid = try #require(loading.solid)
        let guess = try #require(loading.solidGuess)
        try await Task.sleep(for: .milliseconds(300))
        func books() -> [UIView] {
            loading.view.subviews.filter { $0.accessibilityIdentifier == "Honbako.Book.HoverSolid" }
        }
        await loading.prepareOpening(print: nil, earlierPages: nil, layout: (!guess.paired, guess.rightToLeft))
        let relaid = try #require(loading.solid)
        #expect(relaid !== solid && solid.superview == nil)
        #expect(relaid.paired == !guess.paired && relaid.rightToLeft == guess.rightToLeft)
        #expect(books().count == 1 && books().first === relaid, "One book on screen, never two")
        #expect(relaid.choreography.guess?.paired == guess.paired, "It glides from the guessed book's place")
        let handed = try #require(loading.handOverSolid(paired: relaid.paired, rightToLeft: !relaid.rightToLeft,
                                                        paper: .black), "The shut book is handed over, laid out again")
        #expect(handed !== relaid && relaid.superview == nil)
        #expect(handed.paired == relaid.paired && handed.rightToLeft == !relaid.rightToLeft)
        #expect(handed.matches(paired: relaid.paired, rightToLeft: !relaid.rightToLeft, paper: .black))
        #expect(handed.superview === loading.view && !handed.isHidden)
        #expect(loading.solid == nil, "The loading screen keeps no book of its own behind the opening")
        #expect(books().count == 1)
        #expect(loading.handOverSolid(paired: relaid.paired, rightToLeft: relaid.rightToLeft, paper: .white) == nil)
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @Test("The tapped cover lies back as a solid book at once, waits afloat, and survives layout, failure and return")
    func hoverContinuity() async throws {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "sumi-hover-test", key: "book", title: "Hover book"))
        let snapshot = UIGraphicsImageRenderer(size: CGSize(width: 68, height: 100)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 68, height: 100))
        }
        let loading = HonbakoReaderLoadingViewController(book: book, snapshot: snapshot)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "Hover needs the hosted app's visible scene")
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .alert + 1
        window.rootViewController = loading
        window.makeKeyAndVisible()
        defer {
            let wasKeyWindow = window.isKeyWindow
            window.isHidden = true
            window.rootViewController = nil
            if wasKeyWindow { previousKeyWindow?.makeKey() }
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(25))
        loading.beginLoading(from: nil)
        let cover = loading.zoomSourceView
        guard !UIAccessibility.isReduceMotionEnabled else {
            #expect(loading.solid == nil && loading.solidStart == nil)
            await loading.prepareOpening()
            #expect(cover.layer.animation(forKey: "Honbako.Hover") == nil)
            return
        }
        let solid = try #require(loading.solid, "A cover with a print lies back as a solid book at once")
        let start = try #require(loading.solidStart)
        #expect(start <= CACurrentMediaTime())
        #expect(solid.superview === loading.view && solid.completedFrames >= 1)
        #expect(cover.layer.animation(forKey: "Honbako.Hover") == nil)
        let tile = loading.openingSourceFrame(in: loading.view)
        #expect(solid.completedSourceFrame == tile)
        let pill = try #require(loading.view.subviews.flatMap { [$0] + $0.subviews }
            .first { $0.accessibilityIdentifier == "Honbako.Book.LoadingPill" })
        #expect(pill.alpha == 0, "The pill waits until the book has lain back without its pages")
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while solid.completedPitch < HonbakoBookOpeningChoreography.shutPitch * 0.99, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(solid.completedPitch > HonbakoBookOpeningChoreography.shutPitch * 0.99, "It lies right back while it waits")
        #expect(solid.completedOpenness == 1 && solid.completedProgress.map { $0 < 0.01 } == true, "On the tap's clock, waiting for its pages")
        try await Task.sleep(for: .milliseconds(700))
        let waiting = solid.completedPaperFrame
        loading.additionalSafeAreaInsets = UIEdgeInsets(top: 40, left: 60, bottom: 0, right: 0)
        loading.view.setNeedsLayout()
        loading.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        #expect(solid.completedPaperFrame == waiting)
        #expect(loading.openingSourceFrame(in: loading.view) == tile)
        #expect(pill.alpha > 0, "Still loading, it says so")
        let began = ContinuousClock.now
        await loading.prepareOpening()
        #expect(ContinuousClock.now - began < .milliseconds(120))
        #expect(loading.solid === solid && loading.solidStart.map { $0 > start - 0.1 && $0 < start + 0.5 } == true)
        #expect(loading.solid === solid)
        #expect(solid.blankFaces.isEmpty, "Open and waiting, it shows its title leaf and endpaper")
        loading.setBookHidden(true)
        #expect(solid.isHidden && cover.isHidden)
        loading.setBookHidden(false)
        loading.showFailure(HonbakoOpenFailure(kind: .offline))
        let settled = ContinuousClock.now.advanced(by: .seconds(2))
        while loading.solid != nil, ContinuousClock.now < settled { try await Task.sleep(for: .milliseconds(25)) }
        #expect(loading.solid == nil && loading.solidStart == nil, "The solid book has become the flat cover again")
        #expect(cover.alpha == 1 && !cover.isHidden)
        #expect(cover.subviews.first?.alpha == 1, "The cover's own print is back")
        let flat = loading.openingSourceFrame(in: loading.view)
        #expect(abs(flat.minX - cover.frame.minX) < 0.01 && abs(flat.width - cover.frame.width) < 0.01)
        #expect(abs(flat.minY - cover.frame.minY) < 0.01 && abs(flat.height - cover.frame.height) < 0.01)
        let stood = cover.frame
        loading.showLoading()
        let again = try #require(loading.solid)
        #expect(again !== solid && again.completedSourceFrame == stood)
        let slot = CGRect(x: 14, y: 26, width: 90, height: 132)
        await withCheckedContinuation { continuation in
            loading.returnToSource(frame: { slot }) { continuation.resume() }
        }
        #expect(loading.solid == nil && cover.frame == slot)
    }
}
