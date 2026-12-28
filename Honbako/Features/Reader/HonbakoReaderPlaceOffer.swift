import SwiftUI
import UIKit

final class HonbakoReaderPlaceOffer: UIView {
    private var card: UIHostingController<Card>?
    private var hide: Task<Void, Never>?
    private var place: (centre: NSLayoutConstraint, bottom: NSLayoutConstraint, width: NSLayoutConstraint)?
    private(set) var isShown = false
    private static let stay: Duration = .seconds(15)
    private static let overControls: CGFloat = 96

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "Honbako.Reader.PlaceOffer"
        alpha = 0
        isHidden = true
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func show(_ title: String, detail: String, in host: UIViewController, go: @escaping () -> Void) {
        card?.view.removeFromSuperview()
        let content = Card(title: title, detail: detail) { [weak self] in
            self?.dismiss()
            go()
        } close: { [weak self] in self?.dismiss() }
        let card = UIHostingController(rootView: content)
        self.card = card
        card.sizingOptions = .intrinsicContentSize
        card.safeAreaRegions = []
        card.view.backgroundColor = .clear
        card.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card.view)
        NSLayoutConstraint.activate([
            card.view.topAnchor.constraint(equalTo: topAnchor), card.view.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.view.leadingAnchor.constraint(equalTo: leadingAnchor), card.view.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        if superview !== host.view {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            host.view.addSubview(self)
            let safe = host.view.safeAreaLayoutGuide
            place = (centerXAnchor.constraint(equalTo: host.view.leadingAnchor), bottomAnchor.constraint(equalTo: safe.bottomAnchor),
                     widthAnchor.constraint(lessThanOrEqualToConstant: 0))
            if let place { NSLayoutConstraint.activate([place.centre, place.bottom, place.width]) }
        }
        (isShown, isHidden) = (true, false)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = 1 }
        UIAccessibility.post(notification: .layoutChanged, argument: card.view)
        hide?.cancel()
        guard !UIAccessibility.isVoiceOverRunning else { return }
        hide = Task { [weak self] in
            try? await Task.sleep(for: Self.stay)
            if !Task.isCancelled { self?.dismiss() }
        }
    }

    func lay(in host: UIView, overControls: Bool, besideControls: Bool, onRightPage: Bool) {
        guard isShown, let place else { return }
        let bounds = host.bounds, room = besideControls ? bounds.inset(by: host.safeAreaInsets) : bounds
        let left = onRightPage ? bounds.midX : room.minX
        let (centre, width) = ((left + room.maxX) / 2, max(room.maxX - left - 32, 0))
        if place.centre.constant != centre { place.centre.constant = centre }
        if place.width.constant != width { place.width.constant = width }
        let bottom: CGFloat = overControls ? -Self.overControls : -24
        if place.bottom.constant != bottom { place.bottom.constant = bottom }
        host.bringSubviewToFront(self)
    }

    func dismiss(animated: Bool = true) {
        guard isShown else { return }
        isShown = false
        hide?.cancel()
        UIView.animate(withDuration: animated ? 0.2 : 0, delay: 0, options: .beginFromCurrentState) {
            self.alpha = 0
        } completion: { [weak self] _ in
            if let self, !isShown { isHidden = true }
        }
    }

    struct Card: View {
        let title: String, detail: String
        let go: () -> Void, close: () -> Void

        var body: some View {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: .label))
                    Text(verbatim: detail).font(.footnote).foregroundStyle(Color(uiColor: .label).opacity(0.75))
                }
                .accessibilityElement(children: .combine)
                Button("Continue", action: go)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(HonbakoPalette.action)
                    .foregroundStyle(HonbakoPalette.onAction)
                    .fixedSize()
                    .accessibilityIdentifier("Honbako.Reader.PlaceOffer.Go")
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .label).opacity(0.75))
                    .frame(width: 32, height: 44)
                    .contentShape(.rect)
                    .accessibilityIdentifier("Honbako.Reader.PlaceOffer.Close")
            }
            .buttonStyle(.plain)
            .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 6)
            .background(.thickMaterial, in: .rect(cornerRadius: 26, style: .continuous))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }
}
