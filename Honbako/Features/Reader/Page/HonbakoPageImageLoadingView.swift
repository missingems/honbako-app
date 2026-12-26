import UIKit

final class HonbakoPageImageLoadingView: UIView {
    enum State: Equatable { case loading, failed, revealing, hidden }

    private var progress: (spinner: UIActivityIndicatorView, label: UILabel)?
    private var failure: (symbol: UIImageView, detail: UILabel, retry: UIButton)?
    private let contentStack = UIStackView()
    private var onRetry: (() -> Void)?
    private var revealAnimator: UIViewPropertyAnimator?
    private var generation = 0
    private var contentViewport: CGRect?
    private(set) var state: State = .loading
    var isRevealing: Bool { state == .revealing }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = HonbakoPaperSurface.backgroundColor
        overrideUserInterfaceStyle = .light
        show()
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, state == .loading { showProgress() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateContentCenter()
    }

    private func makeProgress() -> (spinner: UIActivityIndicatorView, label: UILabel) {
        if let progress { return progress }
        let spinner = UIActivityIndicatorView(style: .medium), label = UILabel()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 0
        spinner.color = .secondaryLabel
        spinner.isAccessibilityElement = false
        spinner.hidesWhenStopped = true
        let stack = contentStack
        [spinner, label].forEach { stack.addArrangedSubview($0) }
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 340)
        ])
        progress = (spinner, label)
        return (spinner, label)
    }

    private func makeFailure() -> (symbol: UIImageView, detail: UILabel, retry: UIButton) {
        if let failure { return failure }
        let symbol = UIImageView(image: UIImage(systemName: "photo.badge.exclamationmark"))
        symbol.tintColor = .secondaryLabel
        symbol.contentMode = .scaleAspectFit
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: .preferredFont(forTextStyle: .title2))
        symbol.isAccessibilityElement = false
        let detail = UILabel()
        detail.font = .preferredFont(forTextStyle: .subheadline)
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = .secondaryLabel
        detail.textAlignment = .center
        detail.numberOfLines = 0
        let retry = UIButton(type: .system)
        var configuration = UIButton.Configuration.tinted()
        configuration.title = String(localized: "Try Again")
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .init(top: 12, leading: 20, bottom: 12, trailing: 20)
        retry.configuration = configuration
        retry.tintColor = HonbakoLiveAccent.accentUIColor
        retry.titleLabel?.adjustsFontForContentSizeCategory = true
        retry.accessibilityIdentifier = "Honbako.Reader.Page.Retry"
        retry.addAction(UIAction { [weak self] _ in
            guard let self, state == .failed, let onRetry else { return }
            show()
            onRetry()
        }, for: .touchUpInside)
        retry.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        contentStack.insertArrangedSubview(symbol, at: 1)
        [detail, retry].forEach { contentStack.addArrangedSubview($0) }
        failure = (symbol, detail, retry)
        return (symbol, detail, retry)
    }

    private func showFailureParts(_ shown: Bool) {
        guard let failure else { return }
        failure.symbol.isHidden = !shown
        failure.detail.isHidden = !shown
        failure.retry.isHidden = !shown
    }

    func updateContentViewport(_ viewport: CGRect?) {
        contentViewport = viewport
        updateContentCenter()
    }

    private func updateContentCenter() {
        let visible = contentViewport.map { bounds.intersection($0) } ?? bounds
        guard !visible.isNull, !visible.isInfinite, !visible.isEmpty else { return }
        let transform = CGAffineTransform(translationX: visible.midX - bounds.midX,
            y: visible.midY - bounds.midY)
        guard contentStack.transform != transform else { return }
        UIView.performWithoutAnimation { contentStack.transform = transform }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard state == .failed, !isHidden, alpha > 0.01, let retryButton = failure?.retry else { return nil }
        return retryButton.hitTest(retryButton.convert(point, from: self), with: event)
    }

    private func cancelReveal() {
        generation += 1
        revealAnimator?.stopAnimation(true)
        revealAnimator = nil
    }

    func show() {
        cancelReveal()
        state = .loading
        onRetry = nil
        accessibilityIdentifier = "Honbako.Reader.Page.Loading"
        showFailureParts(false)
        isUserInteractionEnabled = false
        isHidden = false
        if window != nil || progress != nil { showProgress() }
    }

    private func showProgress() {
        let (spinner, label) = makeProgress()
        label.text = String(localized: "Loading page")
        label.font = .preferredFont(forTextStyle: .footnote)
        label.isHidden = false
        spinner.startAnimating()
    }

    func showFailure(retry: @escaping () -> Void) {
        cancelReveal()
        state = .failed
        onRetry = retry
        accessibilityIdentifier = "Honbako.Reader.Page.Error"
        let (spinner, label) = makeProgress()
        spinner.stopAnimating()
        label.text = String(localized: "Couldn’t Load Page")
        label.font = .preferredFont(forTextStyle: .headline)
        label.isHidden = false
        makeFailure().detail.text = String(localized: "Try again, or turn the page to keep reading.")
        showFailureParts(true)
        isUserInteractionEnabled = true
        isHidden = false
    }

    func hide() {
        cancelReveal()
        state = .hidden
        onRetry = nil
        progress?.spinner.stopAnimating()
        isHidden = true
        isUserInteractionEnabled = false
    }

    func reveal(_ imageView: UIImageView, animated: Bool, completion: (() -> Void)? = nil) {
        guard imageView.image != nil else { show(); completion?(); return }
        cancelReveal()
        let identity = generation
        onRetry = nil
        progress?.spinner.stopAnimating()
        progress?.label.isHidden = true
        showFailureParts(false)
        isUserInteractionEnabled = false
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            state = .hidden
            imageView.alpha = 1
            isHidden = true
            completion?()
            return
        }
        isHidden = false
        state = .revealing
        imageView.alpha = 0
        let animator = UIViewPropertyAnimator(duration: 0.22, curve: .easeInOut) {
            imageView.alpha = 1
        }
        animator.addCompletion { [weak self] _ in
            guard let self, generation == identity else { return }
            state = .hidden
            isHidden = true
            revealAnimator = nil
            completion?()
        }
        revealAnimator = animator
        animator.startAnimation()
    }
}
