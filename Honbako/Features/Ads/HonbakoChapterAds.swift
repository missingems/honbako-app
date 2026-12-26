import UIKit
#if HONBAKO_ADS
import GoogleMobileAds
import UserMessagingPlatform
#endif

@MainActor
final class HonbakoChapterAds: NSObject {
    static let shared = HonbakoChapterAds()

    private var pacing = HonbakoAdPacing.load()
    private var ready: (page: HonbakoAdPageView, loaded: Date)?
    private static let keeps: TimeInterval = 50 * 60

    var isOn: Bool {
        #if HONBAKO_ADS
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "HonbakoDebugAdsOff") { return false }
        if Self.debugAlways { return true }
        #endif
        return !HonbakoProStore.cachedHasPro
        #else
        return false
        #endif
    }

    #if DEBUG
    private static var debugAlways: Bool { UserDefaults.standard.bool(forKey: "HonbakoDebugAdsAlways") }
    #endif

    private var isDue: Bool {
        #if DEBUG
        if Self.debugAlways { return true }
        #endif
        return pacing.isDue()
    }

    #if DEBUG
    func debugHold(card: UIView, pacing: HonbakoAdPacing) {
        ready = (HonbakoAdPageView(card: card), .now)
        self.pacing = pacing
    }
    var debugHoldsAd: Bool { ready != nil }
    #endif

    func page(ending title: String) -> HonbakoAdPageView? {
        guard isOn, isDue, let ready, Date.now.timeIntervalSince(ready.loaded) < Self.keeps else { return nil }
        ready.page.title = title
        return ready.page
    }

    func shown(_ page: HonbakoAdPageView) {
        guard ready?.page === page else { return }
        #if HONBAKO_ADS
        (page.card as? HonbakoNativeAdCard)?.nativeAd?.rootViewController = page.host
        #endif
        ready = nil
        pacing.showedAd()
        pacing.save()
    }

    func chapterEnded() {
        guard isOn else { return }
        pacing.chapterEnded()
        pacing.save()
        load()
    }

    #if !HONBAKO_ADS
    func prepare(from _: UIViewController) {}
    func load() {}
    var offersPrivacyChoices: Bool { false }
    func showPrivacyChoices() {}
    #else
    private var started = false
    private var starting = false
    private var loader: AdLoader?
    private var retryAfter = Date.distantPast

    private var unitID = HonbakoAdUnit.test

    func prepare(from controller: UIViewController) {
        guard isOn, !started, !starting else { return }
        starting = true
        Task { [weak self, weak controller] in
            guard let unit = await HonbakoAdUnit.current() else {
                self?.starting = false
                return
            }
            self?.unitID = unit
            self?.prepare(unit: unit, from: controller)
        }
    }

    private func prepare(unit: String, from controller: UIViewController?) {
        guard unit != HonbakoAdUnit.test else {
            starting = false
            return start()
        }
        ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters()) { [weak self, weak controller] _ in
            Task { @MainActor in
                guard let self else { return }
                if let controller, controller.viewIfLoaded?.window != nil, controller.presentedViewController == nil {
                    try? await ConsentForm.loadAndPresentIfRequired(from: controller)
                }
                self.starting = false
                if ConsentInformation.shared.canRequestAds { self.start() }
            }
        }
    }

    private func start() {
        guard !started else { return }
        started = true
        let configuration = MobileAds.shared.requestConfiguration
        configuration.maxAdContentRating = .general
        configuration.publisherPrivacyPersonalizationState = .disabled
        configuration.setPublisherFirstPartyIDEnabled(false)
        MobileAds.shared.disableSDKCrashReporting()
        MobileAds.shared.start { [weak self] _ in Task { @MainActor in self?.load() } }
    }

    func load() {
        guard isOn, started, loader?.isLoading != true, Date.now >= retryAfter else { return }
        if let ready, Date.now.timeIntervalSince(ready.loaded) < Self.keeps { return }
        ready = nil
        let loader = AdLoader(adUnitID: unitID, rootViewController: nil, adTypes: [.native], options: nil)
        loader.delegate = self
        self.loader = loader
        loader.load(Request())
    }

    var offersPrivacyChoices: Bool {
        isOn && ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    func showPrivacyChoices() {
        ConsentForm.presentPrivacyOptionsForm(from: nil) { _ in }
    }
    #endif
}

#if HONBAKO_ADS
extension HonbakoChapterAds: NativeAdLoaderDelegate {
    func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) {
        ready = (HonbakoAdPageView(card: HonbakoNativeAdCard(ad: nativeAd)), .now)
    }

    func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: Error) {
        retryAfter = .now.addingTimeInterval(60)
        AppLog.note("No ad: \(error.localizedDescription)")
    }
}

final class HonbakoNativeAdCard: NativeAdView {
    init(ad: NativeAd) {
        super.init(frame: .zero)
        accessibilityIdentifier = "Honbako.Ad.Card"
        overrideUserInterfaceStyle = .light
        backgroundColor = UIColor.white.withAlphaComponent(0.92)
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
        clipsToBounds = true

        let badge = HonbakoAdBadge()
        let advertiser = label(.footnote, color: .secondaryLabel, lines: 1)
        advertiser.text = ad.advertiser
        advertiser.isHidden = ad.advertiser == nil
        let top = UIStackView(arrangedSubviews: [badge, advertiser, UIView()])
        top.spacing = 8
        top.alignment = .center

        let media = MediaView()
        media.contentMode = .scaleAspectFill
        media.clipsToBounds = true
        media.layer.cornerRadius = 10

        let icon = UIImageView(image: ad.icon?.image)
        icon.isHidden = ad.icon?.image == nil
        icon.layer.cornerRadius = 9
        icon.clipsToBounds = true
        let headline = label(.headline, color: .label, lines: 2)
        headline.text = ad.headline
        let body = label(.subheadline, color: .secondaryLabel, lines: 2)
        body.text = ad.body
        body.isHidden = ad.body == nil
        let words = UIStackView(arrangedSubviews: [headline, body])
        words.axis = .vertical
        words.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, words])
        row.spacing = 12
        row.alignment = .center

        var configuration = UIButton.Configuration.filled()
        configuration.title = ad.callToAction
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = .black
        configuration.baseForegroundColor = .white
        let action = UIButton(configuration: configuration)
        action.isUserInteractionEnabled = false
        action.isHidden = ad.callToAction == nil

        let stack = UIStackView(arrangedSubviews: [top, media, row, action])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(14, after: media)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let ratio = ad.mediaContent.aspectRatio > 0 ? min(2, max(1, ad.mediaContent.aspectRatio)) : 1.91
        let shape = media.heightAnchor.constraint(equalTo: media.widthAnchor, multiplier: 1 / ratio)
        shape.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            top.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            icon.widthAnchor.constraint(equalToConstant: 44),
            icon.heightAnchor.constraint(equalToConstant: 44),
            action.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            media.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            media.heightAnchor.constraint(lessThanOrEqualToConstant: 190),
            shape
        ])
        headlineView = headline
        bodyView = body
        advertiserView = advertiser
        iconView = icon
        callToActionView = action
        mediaView = media
        media.mediaContent = ad.mediaContent
        nativeAd = ad
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    private func label(_ style: UIFont.TextStyle, color: UIColor, lines: Int) -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = lines
        return label
    }
}
#endif

final class HonbakoAdBadge: UILabel {
    init() {
        super.init(frame: .zero)
        text = String(localized: "Ad")
        font = .systemFont(ofSize: 12, weight: .bold)
        textColor = .white
        backgroundColor = .darkGray
        textAlignment = .center
        layer.cornerRadius = 5
        clipsToBounds = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 12, height: max(18, size.height + 4))
    }
}
