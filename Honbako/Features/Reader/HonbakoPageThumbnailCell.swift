import UIKit

final class HonbakoPageThumbnailCell: UICollectionViewCell {
    static let reuseID = "Honbako.PageThumbnail"
    private let thumbnail = HonbakoSpreadThumbnailView()
    private(set) var group = 0
    private(set) var previewReady = false
    var onPreviewReady: ((Bool) -> Void)?
    private var paired = false
    var isVertical = false { didSet { if isVertical != oldValue { setNeedsLayout() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(thumbnail)
        isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let count: CGFloat = paired ? 2 : 1
        let preferredHeight = HonbakoScrubberMetrics.pageHeight
        let preferredWidth = preferredHeight * HonbakoScrubberMetrics.pageAspect * count
        let availableWidth = isVertical ? contentView.bounds.height : contentView.bounds.width - 4
        let availableHeight = isVertical ? contentView.bounds.width - 4 : contentView.bounds.height
        let scale = min(1, availableWidth / preferredWidth, availableHeight / preferredHeight)
        let width = preferredWidth * max(0, scale)
        let height = preferredHeight * max(0, scale)
        thumbnail.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        thumbnail.center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        thumbnail.transform = isVertical ? CGAffineTransform(rotationAngle: -.pi / 2) : .identity
    }
    override func prepareForReuse() {
        super.prepareForReuse(); thumbnail.cancelImage(clear: true); contentView.alpha = 1; previewReady = false
    }
    func configure(chapterKey: String = "", group: Int, pages: [Int], reversed: Bool,
                   cached: ((Int) -> UIImage?)? = nil, provider: ((Int) async -> UIImage?)?) {
        self.group = group
        paired = pages.count > 1
        previewReady = false
        let first = pages.first ?? 1
        accessibilityIdentifier = pages.count == 1 ? "Honbako.Reader.Thumbnail.\(first)" : "Honbako.Reader.Spread.\(first)-\(pages.last ?? first)"
        accessibilityLabel = pages.count == 1 ? String(localized: "Page \(first)") : String(localized: "Pages \(first) and \(pages.last ?? first)")
        accessibilityValue = String(localized: "Loading preview")
        accessibilityTraits = .button
        thumbnail.configure(identity: chapterKey, pages: pages, reversed: reversed, cached: cached, provider: provider) { [weak self] ready in
            guard self?.group == group else { return }
            self?.accessibilityValue = ready ? String(localized: "Preview ready") : String(localized: "Preview unavailable")
            self?.previewReady = ready
            self?.onPreviewReady?(ready)
        }
        setNeedsLayout()
    }
    func updateSelection(_ selected: Bool) {
        contentView.alpha = 1
        contentView.transform = .identity
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
    func cancelImage() { thumbnail.cancelImage() }
}
