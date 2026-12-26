import Combine
import UIKit

@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var privacyCover: UIView?
    private var accentObserver: AnyCancellable?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let appWindow = UIWindow(windowScene: windowScene)
        appWindow.rootViewController = HonbakoGridViewController()
        appWindow.tintColor = HonbakoPalette.accentUIColor
        accentObserver = HonbakoLiveAccent.shared.$tint.removeDuplicates().dropFirst().sink { [weak appWindow] tint in
            UIView.animate(withDuration: HonbakoCoverTint.fade(reduceMotion: UIAccessibility.isReduceMotionEnabled) ?? 0) {
                appWindow?.tintColor = HonbakoLiveAccent.color(HonbakoPalette.accentUIColor, for: tint)
            }
        }
        HonbakoAppearance.apply(to: appWindow)
        window = appWindow
        appWindow.makeKeyAndVisible()

        _ = HonbakoAutomationService.shared
        HonbakoWidgetPublisher.shared.start()
        routeFirstURL(in: options.urlContexts)
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        routeFirstURL(in: contexts)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        ReaderPagedWideStore.flush()
        guard Choices.readsInPrivate.value, let window, privacyCover == nil else { return }
        let cover = UIView(frame: window.bounds)
        cover.backgroundColor = .systemBackground
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(cover)
        privacyCover = cover
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        removePrivacyCover()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        removePrivacyCover()
        Task { await OfflineKeeper.shared.appIsInFront() }
    }

    @available(iOS 27.0, *)
    func supportedInterfaceOrientations(for windowScene: UIWindowScene) -> UIInterfaceOrientationMask {
        ReaderRotation.allowed(in: window)
    }

    private func routeFirstURL(in contexts: Set<UIOpenURLContext>) {
        guard let url = contexts.first?.url else { return }
        OpenedLink.follow(url)
    }

    private func removePrivacyCover() {
        privacyCover?.removeFromSuperview()
        privacyCover = nil
    }
}
