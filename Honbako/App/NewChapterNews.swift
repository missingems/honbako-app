import UIKit

@MainActor
final class NewChapterNews {
    static let shared = NewChapterNews()

    private var change: Task<Void, Never>?

    func follow() {
        NotificationCenter.default.addObserver(forName: .init(Choices.tellsOfNewChapters.key), object: nil, queue: .main) { _ in
            Task { @MainActor in self.settle() }
        }
    }

    private func settle() {
        change?.cancel()
        change = Task { await Choices.tellsOfNewChapters.value ? begin() : NotificationManager.shared.clearPendingNotifications() }
    }

    private func begin() async {
        let wasRefusedBefore = await NotificationManager.shared.authorizationStatus() == .denied
        let isAllowed = await NotificationManager.shared.requestAuthorization()
        guard !Task.isCancelled, Choices.tellsOfNewChapters.value else { return }
        guard isAllowed else {
            say(false, as: Choices.tellsOfNewChapters)
            if wasRefusedBefore { pointToSettings() }
            return
        }
        if Choices.looksForChapters.value == "never" { say("daily", as: Choices.looksForChapters) }
        await ChapterWatch.shared.plan()
        await NotificationManager.shared.deliverPendingNotifications()
    }

    private func say<Value>(_ value: Value, as choice: Choice<Value>) {
        choice.value = value
        NotificationCenter.default.post(name: .init(choice.key), object: value)
    }

    private func pointToSettings() {
        AppFront.say("alerts.off.title", NSLocalizedString("alerts.off.message"), answers: [
            UIAlertAction(title: NSLocalizedString("general.cancel"), style: .cancel),
            UIAlertAction(title: NSLocalizedString("general.settings"), style: .default) { _ in
                if let settings = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(settings) }
            }
        ])
    }
}
