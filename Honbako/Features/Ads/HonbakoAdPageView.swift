import SwiftUI
import UIKit

final class HonbakoAdPageView: UIView {
    static let identifier = "Honbako.Reader.ChapterEndAd"
    static let widest: CGFloat = 380

    let card: UIView
    var onContinue: (() -> Void)?
    var title: String? { didSet { titleLabel.text = title } }
    var showsContinue = true { didSet { continueButton.isHidden = !showsContinue } }
    private let titleLabel = UILabel()
    private let continueButton = UIButton(type: .system)

    init(card: UIView) {
        self.card = card
        super.init(frame: .zero)
        accessibilityIdentifier = Self.identifier
        overrideUserInterfaceStyle = .light
        titleLabel.font = .preferredFont(forTextStyle: .title3)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .black
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        titleLabel.accessibilityTraits = .header

        var next = UIButton.Configuration.tinted()
        next.title = String(localized: "Continue Reading")
        next.cornerStyle = .capsule
        next.baseForegroundColor = .black
        next.baseBackgroundColor = .lightGray
        next.contentInsets = .init(top: 12, leading: 24, bottom: 12, trailing: 24)
        continueButton.configuration = next
        continueButton.accessibilityIdentifier = "Honbako.Ad.Continue"
        continueButton.addAction(UIAction { [weak self] _ in self?.onContinue?() }, for: .touchUpInside)

        var remove = UIButton.Configuration.plain()
        remove.title = String(localized: "Remove Ads with Pro")
        remove.baseForegroundColor = .darkGray
        remove.buttonSize = .small
        let removeButton = UIButton(configuration: remove)
        removeButton.accessibilityIdentifier = "Honbako.Ad.Remove"
        removeButton.addAction(UIAction { [weak self] _ in self?.offerPro() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, card, continueButton, removeButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.setCustomSpacing(4, after: continueButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.widthAnchor.constraint(equalTo: stack.widthAnchor),
            continueButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            removeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func fittingSize(in width: CGFloat) -> CGSize {
        let width = max(1, min(Self.widest, width))
        let height = systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                             verticalFittingPriority: .fittingSizeLevel).height
        return CGSize(width: width, height: height.rounded(.up))
    }

    func lay(in bounds: CGRect, insets: UIEdgeInsets) {
        let room = bounds.inset(by: insets).insetBy(dx: 20, dy: 16)
        guard room.width > 40, room.height > 40 else { return }
        let size = fittingSize(in: room.width)
        let scale = min(1, room.height / max(1, size.height))
        transform = .identity
        self.bounds = CGRect(origin: .zero, size: size)
        center = CGPoint(x: room.midX, y: room.midY)
        transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    var host: UIViewController? {
        var responder: UIResponder? = self
        while let current = responder, !(current is UIViewController) { responder = current.next }
        return responder as? UIViewController
    }

    private func offerPro() {
        guard let controller = host, controller.presentedViewController == nil else { return }
        controller.present(UIHostingController(rootView: HonbakoProView(feature: .noAds)), animated: true)
    }
}

final class HonbakoAdCoverView: UIView {
    private weak var page: HonbakoAdPageView?
    private let insets: () -> UIEdgeInsets

    init(page: HonbakoAdPageView?, insets: @escaping () -> UIEdgeInsets) {
        self.page = page
        self.insets = insets
        super.init(frame: .zero)
        backgroundColor = HonbakoPaperSurface.backgroundColor
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if let page { addSubview(page) }
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let page, page.superview === self { page.lay(in: bounds, insets: insets()) }
    }
}
