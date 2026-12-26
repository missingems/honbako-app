@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderControlsLifecycleTests {
    @Test("Foreground activation preserves visible controls and restores their status presentation")
    func foregroundKeepsVisibleControls() throws {
        try withReader { reader, scene in
            reader.showBars()
            #expect(!reader.barsHidden)
            #expect(reader.navigationController?.isNavigationBarHidden == false)
            let center = NotificationCenter.default
            center.post(name: UIScene.willDeactivateNotification, object: scene)
            center.post(name: UIScene.willEnterForegroundNotification, object: scene)
            center.post(name: UIScene.didActivateNotification, object: scene)
            #expect(!reader.barsHidden)
            #expect(!reader.prefersStatusBarHidden)

            reader.tuckControlsAway()
            #expect(reader.navigationController?.isNavigationBarHidden == true)
            center.post(name: UIScene.willDeactivateNotification, object: scene)
            center.post(name: UIScene.willEnterForegroundNotification, object: scene)
            center.post(name: UIScene.didActivateNotification, object: scene)
            #expect(reader.barsHidden, "Foreground must also preserve an explicit hide")
            #expect(reader.prefersStatusBarHidden)
        }
    }

    @Test("Deactivation closes the session but keeps the status bar; the background hides it; returning restores both")
    func sceneActivationRestartsSession() throws {
        try withReader { reader, scene in
            let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 90)).image { context in
                UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
            }
            reader.take(.listed((0..<8).map { ChapterPage(sourceId: "sumi-controls-lifecycle-test", chapterId: "first",
                                               index: $0, image: image) }))
            reader.take(.showing(2...2, height: nil))
            reader.showBars()
            #expect(reader.session.isPresent)
            #expect(!reader.prefersStatusBarHidden)

            try #require(reader.viewIfLoaded?.window?.windowScene === scene, "The reader observes its own scene")
            let center = NotificationCenter.default
            center.post(name: UIScene.willDeactivateNotification, object: scene)
            #expect(!reader.session.isPresent, "Deactivation saves and closes the reading session")
            #expect(!reader.prefersStatusBarHidden, "Deactivation alone (Control Centre, an alert) keeps the status bar")
            center.post(name: UIScene.didEnterBackgroundNotification, object: scene)
            #expect(reader.prefersStatusBarHidden, "The scene in the background hides the status bar")
            #expect(!reader.barsHidden, "Hiding the status bar leaves the controls as they were")

            center.post(name: UIScene.willEnterForegroundNotification, object: scene)
            center.post(name: UIScene.didActivateNotification, object: scene)
            #expect(reader.session.isPresent, "Returning to the reader starts a new session")
            #expect(!reader.prefersStatusBarHidden, "Activation restores the status bar from the visible controls")
            let resumed = reader.session.presence?.since
            center.post(name: UIScene.didActivateNotification, object: scene)
            #expect(reader.session.presence?.since == resumed, "Only an absent session is started")

            reader.tuckControlsAway()
            center.post(name: UIScene.willDeactivateNotification, object: scene)
            center.post(name: UIScene.didActivateNotification, object: scene)
            #expect(reader.prefersStatusBarHidden, "Hidden controls keep the status bar hidden after activation")
        }
    }

    @Test("Unowned scene lifecycle notifications cannot hide or alter the reader controls")
    func unownedActivationKeepsControls() throws {
        try withReader { reader, _ in
            reader.showBars()
            for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification,
                         UIScene.willEnterForegroundNotification, UIScene.didActivateNotification] {
                NotificationCenter.default.post(name: name, object: nil)
                #expect(!reader.barsHidden)
                #expect(!reader.prefersStatusBarHidden)
            }
            reader.toggleBarVisibility()
            #expect(reader.barsHidden)
            reader.toggleBarVisibility()
            #expect(!reader.barsHidden)
        }
    }

    @Test("Only a cancelled book close restores reader controls")
    func closeOutcomeControlsVisibility() throws {
        try withReader { reader, _ in
            reader.showBars()
            reader.honbakoBookClosingBegan()
            reader.honbakoSetBookTransitioning(true)
            reader.honbakoSetBookTransitioning(false)
            #expect(reader.honbakoIsClosing)
            #expect(reader.barsHidden)
            reader.honbakoBookClosingCancelled()
            #expect(!reader.honbakoIsClosing)
            #expect(!reader.barsHidden)
        }
    }

    @Test("A book opens immersive: its title and scrubber wait for a tap")
    func openingKeepsControlsHidden() throws {
        try withReader { reader, _ in
            reader.honbakoIsPreparingOpening = true
            reader.honbakoDidOpenPreparedBook()
            #expect(!reader.honbakoIsPreparingOpening)
            #expect(reader.barsHidden, "Opening must not flash the bars")
            #expect(reader.navigationController?.isNavigationBarHidden == true)
            reader.toggleBarVisibility()
            #expect(!reader.barsHidden, "A tap shows them")
        }
    }

    @Test("A reopened book stays immersive after it lands: nothing but a tap shows its bars")
    func reopeningKeepsControlsHidden() async throws {
        try await withLiveReader { reader, scene in
            reader.honbakoIsPreparingOpening = true
            reader.honbakoSetBookTransitioning(true)
            reader.honbakoDidOpenPreparedBook()
            reader.honbakoSetBookTransitioning(false)
            reader.beginAppearanceTransition(true, animated: false)
            reader.endAppearanceTransition()
            let center = NotificationCenter.default
            center.post(name: UIScene.willEnterForegroundNotification, object: scene)
            center.post(name: UIScene.didActivateNotification, object: scene)
            try await Task.sleep(for: .milliseconds(900))
            #expect(reader.barsHidden, "Nothing but a tap may show the bars after a reopen")
            #expect(reader.navigationController?.isNavigationBarHidden == true)
            reader.toggleBarVisibility()
            #expect(!reader.barsHidden, "A tap shows them")
        }
    }

    @Test("Letting go of the pages hides the bars only with Reader.hideBarsOnSwipe", arguments: [false, true])
    func barsAfterSwipe(hides: Bool) throws {
        try withReader { reader, _ in
            let defaults = UserDefaults.standard
            var values = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            values["Reader.hideBarsOnSwipe"] = hides
            defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
            reader.showBars()
            reader.take(.dragged)
            #expect(reader.barsHidden == hides)
        }
    }

    private func withReader(_ check: (ReaderViewController, UIWindowScene) throws -> Void) throws {
        let live = try LiveReader()
        defer { live.tearDown() }
        try check(live.reader, live.scene)
    }

    private func withLiveReader(_ check: (ReaderViewController, UIWindowScene) async throws -> Void) async throws {
        let live = try LiveReader()
        defer { live.tearDown() }
        try await check(live.reader, live.scene)
    }

    private struct LiveReader {
        let reader: ReaderViewController
        let scene: UIWindowScene
        let window: UIWindow
        let original: [String: Any]

        init() throws {
            let defaults = UserDefaults.standard
            original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            var values = original
            values["General.incognitoMode"] = true
            values["Reader.liveText"] = false
            defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
            reader = ReaderViewController(source: nil,
                manga: HonbakoKit.Manga(sourceKey: "sumi-controls-lifecycle-test", key: "book", title: "Toolbar lifecycle"),
                chapter: .init(key: "first"), startPage: 1)
            reader.honbakoIsPreparingOpening = true
            let container = HonbakoDirectReaderController(content: reader)
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) else {
                defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain)
                throw LiveReaderError.noScene
            }
            self.scene = scene
            window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
            window.rootViewController = container
            window.isHidden = false
            container.loadViewIfNeeded()
            reader.loadViewIfNeeded()
            window.layoutIfNeeded()
            reader.honbakoIsPreparingOpening = false
        }

        func tearDown() {
            reader.honbakoIsPreparingOpening = true
            window.isHidden = true
            window.rootViewController = nil
            UserDefaults.standard.setVolatileDomain(original, forName: UserDefaults.argumentDomain)
        }
    }

    private enum LiveReaderError: Error { case noScene }
}
