import SwiftUI
import UIKit

@MainActor
enum AppFront {
    static var window: UIWindow? {
        let candidates = UIApplication.shared.connectedScenes
            .compactMap { ($0.delegate as? SceneDelegate)?.window }
            .filter { !$0.isHidden }
        func rank(_ window: UIWindow) -> Int {
            (window.windowScene?.activationState == .foregroundActive ? 2 : 0) + (window.isKeyWindow ? 1 : 0)
        }
        return candidates.max { rank($0) < rank($1) }
    }

    static var openBook: MangaIdentifier? {
        (window?.rootViewController?.presentedViewController as? HonbakoDirectReaderController)?.readerViewController?.manga.identifier
    }

    static var top: UIViewController? {
        sequence(first: window?.rootViewController) { screen in
            screen?.presentedViewController.flatMap { $0.isBeingDismissed ? nil : $0 }
        }
        .reduce(nil) { $1 ?? $0 }
    }

    static func show(_ screen: some View) { top?.present(UIHostingController(rootView: screen), animated: true) }

    static func say(_ title: String, _ message: String, answers: [UIAlertAction] = []) {
        let alert = UIAlertController(title: NSLocalizedString(title), message: message, preferredStyle: .alert)
        let answers = answers.isEmpty ? [UIAlertAction(title: NSLocalizedString("general.ok"), style: .default)] : answers
        answers.forEach(alert.addAction)
        top?.present(alert, animated: true)
    }

    private static var waiting = 0
    private static var curtain: UIViewController?

    static func wait<Answer>(for work: () async -> Answer) async -> Answer {
        waiting += 1
        if waiting == 1 { lower() }
        let answer = await work()
        waiting -= 1
        if waiting == 0 { await lift() }
        return answer
    }

    private static func lower() {
        guard let top else { return }
        let screen = UIHostingController(rootView: Curtain())
        screen.view.backgroundColor = .clear
        screen.isModalInPresentation = true
        (screen.modalPresentationStyle, screen.modalTransitionStyle) = (.overFullScreen, .crossDissolve)
        top.present(screen, animated: true)
        curtain = screen
    }

    private static func lift() async {
        guard let screen = curtain else { return }
        curtain = nil
        guard screen.presentingViewController != nil else { return }
        await withCheckedContinuation { gone in screen.dismiss(animated: true) { gone.resume() } }
    }

    private struct Curtain: View {
        @State private var wasLit = false

        var body: some View {
            ProgressView(NSLocalizedString("general.loading"))
                .controlSize(.large)
                .padding(28)
                .background(.regularMaterial, in: .rect(cornerRadius: 20))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.35))
                .onAppear {
                    wasLit = UIApplication.shared.isIdleTimerDisabled
                    UIApplication.shared.isIdleTimerDisabled = true
                }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = wasLit }
        }
    }
}
