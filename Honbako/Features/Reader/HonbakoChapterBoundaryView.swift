import HonbakoKit
import UIKit

final class HonbakoChapterBoundaryView: UIView {
    let titleLabel = UILabel()
    let detailLabel = UILabel()
    let continueButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let progress = UIActivityIndicatorView(style: .large)
    var onContinue: (() -> Void)?
    var namesBeginning = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "Honbako.Reader.ChapterBoundary"
        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.textAlignment = .center
        detailLabel.font = .preferredFont(forTextStyle: .body)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.numberOfLines = 0
        detailLabel.textAlignment = .center
        for button in [continueButton, closeButton] {
            var configuration = UIButton.Configuration.tinted()
            configuration.cornerStyle = .capsule
            configuration.contentInsets = .init(top: 12, leading: 20, bottom: 12, trailing: 20)
            button.configuration = configuration
            button.titleLabel?.adjustsFontForContentSizeCategory = true
        }
        continueButton.accessibilityIdentifier = "Honbako.Reader.ContinueChapter"
        continueButton.addAction(UIAction { [weak self] _ in self?.onContinue?() }, for: .touchUpInside)
        closeButton.accessibilityIdentifier = "Honbako.Reader.FinishedBookClose"
        closeButton.configuration?.title = String(localized: "Close Book")
        closeButton.isHidden = true
        closeButton.addAction(UIAction { [weak self] _ in self?.closeReader() }, for: .touchUpInside)
        progress.hidesWhenStopped = true
        applyColors(background: HonbakoPaperSurface.backgroundColor, text: .black, secondary: .darkGray, fill: .lightGray)
        let stack = UIStackView(arrangedSubviews: [progress, titleLabel, detailLabel, continueButton, closeButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.setCustomSpacing(24, after: detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            continueButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func applyTextTheme() {
        let text = ReadingPaper.shownInk
        applyColors(background: ReadingPaper.shownGround, text: text,
                    secondary: text.withAlphaComponent(0.6), fill: text.withAlphaComponent(0.5))
    }

    private func applyColors(background: UIColor, text: UIColor, secondary: UIColor, fill: UIColor) {
        backgroundColor = background
        titleLabel.textColor = text
        detailLabel.textColor = secondary
        progress.color = secondary
        for button in [continueButton, closeButton] {
            button.configuration?.baseForegroundColor = text
            button.configuration?.baseBackgroundColor = fill
        }
    }

    private func closeReader() { enclosingReader?.close() }

    func showLoading() {
        shown = nil
        titleLabel.text = String(localized: "Loading Chapter")
        detailLabel.text = nil
        detailLabel.isHidden = true
        continueButton.isHidden = true
        closeButton.isHidden = true
        onContinue = nil
        progress.startAnimating()
    }

    func showError(retry: @escaping () -> Void) {
        shown = nil
        progress.stopAnimating()
        titleLabel.text = String(localized: "Chapter Unavailable")
        detailLabel.text = String(localized: "This chapter couldn’t be loaded. Try again.")
        detailLabel.isHidden = false
        continueButton.configuration?.title = String(localized: "Try Again")
        continueButton.isHidden = false
        closeButton.isHidden = true
        onContinue = retry
    }

    private var shown: ReaderChapterCrossing?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, let shown, closeButton.isHidden == isEndOfBook(shown) { show(shown) }
    }

    private func isEndOfBook(_ crossing: ReaderChapterCrossing) -> Bool {
        guard crossing.side == .next, crossing.to == nil else { return false }
        guard let reader = enclosingReader else { return true }
        return crossing.from.map(reader.endsBook) ?? false
    }

    private var enclosingReader: ReaderViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let reader = current as? ReaderViewController { return reader }
            responder = current.next
        }
        return nil
    }

    func show(_ crossing: ReaderChapterCrossing) {
        progress.stopAnimating()
        shown = crossing
        let finishedBook = isEndOfBook(crossing)
        if crossing.side == .previous, crossing.to == nil {
            titleLabel.text = namesBeginning ? String(localized: "The Beginning") : nil
        } else if finishedBook {
            titleLabel.text = String(localized: "You’ve Reached the End")
        } else if let number = crossing.finished?.chapterNumber {
            let number = String(format: "%g", Double(number))
            titleLabel.text = String(localized: "Chapter \(number) End")
        } else {
            titleLabel.text = String(localized: "Chapter End")
        }
        detailLabel.text = finishedBook ? String(localized: "There are no more chapters to read.") : nil
        detailLabel.isHidden = !finishedBook
        continueButton.configuration?.title = nil
        continueButton.isHidden = true
        closeButton.isHidden = !finishedBook
        onContinue = nil
    }
}
