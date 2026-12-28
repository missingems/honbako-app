import SwiftUI

extension ReaderViewController {
    var honbakoJapaneseLearningAvailable: Bool {
        HonbakoJapaneseTextRecognizer.readsColumns && kind != .text
    }

    var honbakoJapaneseLearningPolicy: HonbakoJapaneseLearningPolicy {
        .init(requested: honbakoJapaneseLearningEnabled && honbakoJapaneseLearningAvailable, hasPro: HonbakoProStore.cachedHasPro)
    }

    func honbakoJapaneseProAccessChanged() {
        honbakoJapaneseLearningEnabled = HonbakoRomajiChoice.isOn(for: manga.identifier) && HonbakoProStore.cachedHasPro
        if !honbakoJapaneseLearningEnabled { honbakoDismissJapanesePhrase() }
        honbakoConfigureJapaneseLearning()
    }

    func honbakoConfigureJapaneseLearning() {
        let enabled = honbakoJapaneseLearningPolicy.enabled
        reader?.configureJapaneseLearning(enabled: enabled) { [weak self] region, wordID, anchor in
            self?.honbakoShowJapanesePhrase(region: region, wordID: wordID, windowAnchor: anchor)
        }
        reader?.setJapaneseLearningActive(honbakoJapaneseLearningActive && enabled)
    }

    func honbakoSetJapaneseLearningEnabled(_ enabled: Bool) {
        if HonbakoProStore.cachedHasPro { HonbakoRomajiChoice.set(enabled, for: manga.identifier) }
        honbakoJapaneseLearningEnabled = enabled && HonbakoProStore.cachedHasPro
        if !honbakoJapaneseLearningEnabled { honbakoDismissJapanesePhrase() }
        honbakoConfigureJapaneseLearning()
    }

    func honbakoSetJapaneseLearningActive(_ active: Bool) {
        honbakoJapaneseLearningActive = active
        if !active { honbakoDismissJapanesePhrase() }
        reader?.setJapaneseLearningActive(active && honbakoJapaneseLearningPolicy.enabled)
    }

    private func honbakoShowJapanesePhrase(region: HonbakoJapaneseRegion, wordID: Int?, windowAnchor: CGRect) {
        guard honbakoJapaneseLearningPolicy.enabled, honbakoJapaneseLearningActive,
              presentedViewController == nil, view.window != nil,
              view.window?.windowScene?.activationState == .foregroundActive else { return }
        let panel = HonbakoJapanesePhraseController(rootView: HonbakoJapanesePhraseView(
            text: region.text, confidence: region.confidence, initialWordID: wordID))
        panel.onFinished = { [weak self, weak panel] in
            guard let self, honbakoJapanesePhraseController === panel else { return }
            honbakoJapanesePhraseController = nil
            honbakoJapanesePhraseViewport = nil
        }
        panel.view.tintColor = HonbakoLiveAccent.accentUIColor
        panel.view.backgroundColor = .systemGroupedBackground
        panel.modalPresentationStyle = .popover
        panel.preferredContentSize = CGSize(width: 360, height: min(560, max(320, view.bounds.height - 48)))
        let anchor = view.convert(windowAnchor, from: nil).intersection(view.bounds.inset(by: view.safeAreaInsets))
        panel.popoverPresentationController?.sourceView = view
        panel.popoverPresentationController?.sourceRect = anchor.isNull ? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1) : anchor
        panel.popoverPresentationController?.backgroundColor = .systemGroupedBackground
        let adaptiveSheet = panel.popoverPresentationController?.adaptiveSheetPresentationController
        adaptiveSheet?.detents = [.medium(), .large()]
        adaptiveSheet?.prefersGrabberVisible = true
        adaptiveSheet?.prefersEdgeAttachedInCompactHeight = true
        adaptiveSheet?.widthFollowsPreferredContentSizeWhenEdgeAttached = true
        honbakoJapanesePhraseController = panel
        honbakoJapanesePhraseViewport = view.bounds.size
        present(panel, animated: true)
    }

    func honbakoDismissJapanesePhrase() {
        guard let panel = honbakoJapanesePhraseController else { return }
        honbakoJapanesePhraseController = nil
        honbakoJapanesePhraseViewport = nil
        panel.dismiss(animated: false)
    }
}

private final class HonbakoJapanesePhraseController: UIHostingController<HonbakoJapanesePhraseView> {
    var onFinished: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        let finish = onFinished
        onFinished = nil
        finish?()
    }
}
