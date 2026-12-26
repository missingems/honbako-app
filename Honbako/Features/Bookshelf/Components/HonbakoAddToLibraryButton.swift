import SwiftUI
import UIKit

struct HonbakoAddToLibraryButton: View {
    let book: HonbakoBook
    let isInLibrary: Bool
    let isAdding: Bool
    let add: () -> Void

    var body: some View {
        HonbakoAddMark(book: book, isInLibrary: isInLibrary, isAdding: isAdding, add: add)
    }
}

private struct HonbakoAddMark: UIViewRepresentable {
    let book: HonbakoBook
    let isInLibrary: Bool
    let isAdding: Bool
    let add: () -> Void
    private static let idle = HonbakoIdleViews<HonbakoAddMarkView>()

    func makeUIView(context: Context) -> HonbakoAddMarkView {
        let view = Self.idle.take() ?? HonbakoAddMarkView()
        show(in: view, context)
        return view
    }

    func updateUIView(_ view: HonbakoAddMarkView, context: Context) { show(in: view, context) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HonbakoAddMarkView, context: Context) -> CGSize? {
        HonbakoAddMarkView.size
    }

    static func dismantleUIView(_ view: HonbakoAddMarkView, coordinator: ()) {
        view.leave()
        idle.put(view)
    }

    private func show(in view: HonbakoAddMarkView, _ context: Context) {
        view.add = add
        view.show(book, isInLibrary: isInLibrary, isAdding: isAdding,
                  typeSize: context.environment.dynamicTypeSize, isBold: context.environment.legibilityWeight == .bold,
                  mirrored: context.environment.layoutDirection == .rightToLeft)
    }
}

final class HonbakoAddMarkView: UIView, UIGestureRecognizerDelegate {
    static let side: CGFloat = 32
    static let inset: CGFloat = 6
    static let size = CGSize(width: 48, height: 48)

    var add: () -> Void = {}
    private let glass: UIVisualEffectView
    let symbol = UIImageView(frame: CGRect(x: 0, y: 0, width: side, height: side))
    private(set) var spinner: UIView?
    private var bookID: MangaIdentifier?
    private var title: String?
    private(set) var isInLibrary = false
    private var isAdding = false
    private var mirrored = false

    init() {
        glass = UIVisualEffectView(effect: HonbakoSystemLooks.glass(isInteractive: true))
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        symbol.contentMode = .center
        symbol.tintColor = .label
        addSubview(glass)
        glass.contentView.addSubview(symbol)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        addGestureRecognizer(tap)
        isAccessibilityElement = true
        place()
    }
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { Self.size }

    override func layoutSubviews() {
        super.layoutSubviews()
        place()
    }

    private func place() {
        let frame = CGRect(x: mirrored ? Self.inset : bounds.width - Self.inset - Self.side,
                           y: bounds.height - Self.inset - Self.side, width: Self.side, height: Self.side)
        guard glass.frame != frame else { return }
        glass.frame = frame
        glass.honbakoRoundIntoCapsule()
    }

    func leave() {
        add = {}
        bookID = nil
        title = nil
        symbol.layer.removeAllAnimations()
    }

    func show(_ book: HonbakoBook, isInLibrary: Bool, isAdding: Bool, typeSize: DynamicTypeSize, isBold: Bool, mirrored: Bool) {
        let isSame = bookID == book.id
        let joins = isSame && isInLibrary && !self.isInLibrary
        bookID = book.id
        title = book.title
        if mirrored != self.mirrored {
            self.mirrored = mirrored
            setNeedsLayout()
        }
        self.isInLibrary = isInLibrary
        isUserInteractionEnabled = !isInLibrary && !isAdding
        let image = Self.image(isInLibrary ? "checkmark" : "plus", typeSize: typeSize, isBold: isBold)
        if symbol.image !== image {
            if let image, joins, window != nil, !self.isAdding { symbol.setSymbolImage(image, contentTransition: .replace) }
            else { symbol.image = image }
        }
        if isAdding != self.isAdding || !isSame {
            self.isAdding = isAdding
            if isAdding { mountSpinner() }
            let change = { [symbol, spinner] in
                symbol.alpha = isAdding ? 0 : 1
                spinner?.alpha = isAdding ? 1 : 0
            }
            if isSame, window != nil {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState],
                               animations: change) { [weak self] _ in self?.dropSpinner() }
            } else {
                change()
                dropSpinner()
            }
        }
        if joins { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    private func mountSpinner() {
        guard spinner == nil else { return }
        let view = UIHostingConfiguration {
            ProgressView().controlSize(.small)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
        }.margins(.all, 0).minSize(width: 0, height: 0).makeContentView()
        view.frame = symbol.frame
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.alpha = 0
        glass.contentView.addSubview(view)
        spinner = view
    }

    private func dropSpinner() {
        guard !isAdding else { return }
        spinner?.removeFromSuperview()
        spinner = nil
    }

    @objc private func tapped() { add() }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other.view?.isDescendant(of: self) == true
    }

    private struct Drawn: Hashable { let name: String, typeSize: DynamicTypeSize, isBold: Bool }
    private static var images: [Drawn: UIImage] = [:]

    private static func image(_ name: String, typeSize: DynamicTypeSize, isBold: Bool) -> UIImage? {
        let drawn = Drawn(name: name, typeSize: typeSize, isBold: isBold)
        if let known = images[drawn] { return known }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let points = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize
        let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(
            font: .systemFont(ofSize: points, weight: isBold ? .heavy : .bold)))
        images[drawn] = image
        return image
    }

    override var accessibilityLabel: String? {
        get { isInLibrary ? String(localized: "In Your Library") : String(localized: "Add to Library") }
        set {}
    }
    override var accessibilityValue: String? {
        get { title }
        set {}
    }
    override var accessibilityTraits: UIAccessibilityTraits {
        get { isInLibrary ? .none : .button }
        set {}
    }
    override var accessibilityIdentifier: String? {
        get { bookID.map { "Honbako.Add.\($0.sourceKey):\($0.mangaKey)" } }
        set {}
    }
    override func accessibilityActivate() -> Bool {
        guard isUserInteractionEnabled else { return false }
        add()
        return true
    }
}
