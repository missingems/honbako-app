import UIKit

final class HonbakoReaderChapterHUD: UIView {
    private let label = UILabel()
    private let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private var hide: Task<Void, Never>?
    private var bottom: NSLayoutConstraint?
    private static let overControls: CGFloat = 96

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "Honbako.Reader.ChapterHUD"
        isUserInteractionEnabled = false
        alpha = 0
        material.clipsToBounds = true
        material.translatesAutoresizingMaskIntoConstraints = false
        addSubview(material)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false
        material.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            material.topAnchor.constraint(equalTo: topAnchor),
            material.bottomAnchor.constraint(equalTo: bottomAnchor),
            material.leadingAnchor.constraint(equalTo: leadingAnchor),
            material.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: material.contentView.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: material.contentView.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: material.contentView.leadingAnchor, constant: 18),
            label.trailingAnchor.constraint(equalTo: material.contentView.trailingAnchor, constant: -18)
        ])
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    var text: String? { label.text }

    override func layoutSubviews() {
        super.layoutSubviews()
        material.layer.cornerRadius = bounds.height / 2
    }

    func show(_ text: String, in host: UIView, overControls: Bool, duration: TimeInterval = 1.6) {
        label.text = text
        if superview !== host {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(self)
            let bottom = bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor)
            self.bottom = bottom
            NSLayoutConstraint.activate([
                centerXAnchor.constraint(equalTo: host.centerXAnchor),
                bottom,
                widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -48)
            ])
        }
        bottom?.constant = overControls ? -Self.overControls : -24
        host.bringSubviewToFront(self)
        UIAccessibility.post(notification: .announcement, argument: text)
        hide?.cancel()
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = 1 }
        hide = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled else { return }
            UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = 0 }
        }
    }
}
