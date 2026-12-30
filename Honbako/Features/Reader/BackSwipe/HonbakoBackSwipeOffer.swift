import SwiftUI
import UIKit

@MainActor
struct HonbakoBackSwipeOffer {
    static let made = "Reader.backSwipesOffered"

    var isOffered = HonbakoBackSwipes.isOffered
    var showsCover: Bool
    var isQuiet: Bool

    func isDue(_ defaults: UserDefaults = .standard) -> Bool {
        isOffered && showsCover && isQuiet && !UIAccessibility.isVoiceOverRunning && Self.isNew(defaults)
    }

    static func isNew(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: made) && !defaults.bool(forKey: HonbakoBackSwipes.setting)
    }
}

struct HonbakoBackSwipeOfferView: View {
    var cover: UIImage?
    var readsRightToLeft = true
    var turnOn: () -> Void
    var close: () -> Void
    var measured: (CGFloat) -> Void = { _ in }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HonbakoBackSwipeScene(cover: cover, readsRightToLeft: readsRightToLeft)
                    .aspectRatio(2, contentMode: .fit)
                    .frame(maxWidth: 560)
                VStack(spacing: 8) {
                    Text(NSLocalizedString("reader.backSwipes"))
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(NSLocalizedString("reader.backSwipes.offer"))
                        .font(.body)
                        .honbakoPaperInk()
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
                .padding(.top, 8)
                VStack(spacing: 4) {
                    Button(action: turnOn) { Text("Turn On").font(.headline).frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .tint(HonbakoPalette.action)
                        .foregroundStyle(HonbakoPalette.onAction)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("Honbako.BackSwipes.TurnOn")
                    Button(action: close) {
                        Text("Not Now")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(HonbakoPalette.accent)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("Honbako.BackSwipes.NotNow")
                }
                .frame(maxWidth: 360)
                .padding(.top, 24)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { HonbakoPaperBackground().ignoresSafeArea() }
        .accessibilityIdentifier("Honbako.BackSwipes.Offer")
    }
}

extension HonbakoDirectReaderController {
    func offerBackSwipes(whileCoverShows showsCover: @escaping @MainActor () -> Bool) {
        guard HonbakoBackSwipes.isOffered, HonbakoBackSwipeOffer.isNew(), offeringBackSwipes == nil else { return }
        offeringBackSwipes = Task { [weak self] in
            defer { self?.offeringBackSwipes = nil }
            var quiet = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, showsCover(), HonbakoBackSwipeOffer.isNew() else { return }
                quiet = HonbakoBackSwipeOffer(showsCover: true, isQuiet: liesStill).isDue() ? quiet + 1 : 0
                if quiet >= 3 { return showBackSwipeOffer() }
            }
        }
    }

    private var liesStill: Bool {
        guard let reader = readerViewController, presentingViewController != nil, presentedViewController == nil, reader.presentedViewController == nil,
              transitionCoordinator == nil, view.window != nil, UIApplication.shared.applicationState == .active else { return false }
        return !reader.honbakoIsPreparingOpening && !reader.honbakoIsClosing && reader.honbakoPagesForWatch != nil
    }

    func showBackSwipeOffer() {
        guard let reader = readerViewController else { return }
        UserDefaults.standard.set(true, forKey: HonbakoBackSwipeOffer.made)
        let close = { [weak self] () -> Void in self?.dismiss(animated: true) }
        let height = Height()
        weak var shown: UISheetPresentationController?
        let offer = HonbakoBackSwipeOfferView(cover: HonbakoCoverArtworkLoader.shared.cachedCover(for: reader.bookInHand),
                                              readsRightToLeft: reader.readsRightToLeft, turnOn: {
            HonbakoBackSwipes.turnOn()
            close()
        }, close: close, measured: {
            guard height.value != $0 else { return }
            height.value = $0
            shown?.animateChanges { shown?.invalidateDetents() }
        })
        let sheet = UIHostingController(rootView: offer.onDisappear { [weak reader] in
            if let reader, !reader.honbakoIsClosing { _ = reader.becomeFirstResponder() }
        })
        shown = sheet.sheetPresentationController
        shown?.detents = [.custom { min(height.value ?? 480, $0.maximumDetentValue) }]
        present(sheet, animated: true)
    }

    private final class Height { var value: CGFloat? }
}
