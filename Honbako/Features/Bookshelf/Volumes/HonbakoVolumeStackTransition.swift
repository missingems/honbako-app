import UIKit

@MainActor
final class HonbakoVolumeStackTransition {
    struct Card {
        let key: String
        let image: UIImage?
    }

    static let stackLimit = 5
    static let opening = HonbakoMotion.lift
    static let closing = HonbakoMotion.settle

    private let container: UIView
    private let overlay = UIView()

    init(container: UIView) {
        self.container = container
        overlay.frame = container.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.accessibilityElementsHidden = true
        overlay.accessibilityIdentifier = "Honbako.Volumes.Stack"
        container.addSubview(overlay)
    }

    func remove() { overlay.removeFromSuperview() }

    func open(_ stack: [Card], from origin: CGRect, seriesImage: UIImage?,
              into targets: [String: CGRect], revealing backdrop: UIView) async {
        let cards = stack.enumerated().map { index, volume in
            let card = HonbakoVolumeStackCardView(image: index == 0 ? (seriesImage ?? volume.image) : volume.image)
            card.frame = origin
            card.restShadowPath()
            overlay.insertSubview(card, at: 0)
            return card
        }
        guard let top = cards.first, let first = stack.first else { return }
        top.show(first.image, animated: true, duration: Self.opening.duration * 0.6)
        let center = targets[first.key].map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: origin.midX, y: origin.midY)
        for card in cards { card.arc(duration: Self.opening.duration) }
        await Self.animate(Self.opening, cards: cards) {
            backdrop.alpha = 1
            for (card, volume) in zip(cards, stack) {
                if let target = targets[volume.key] {
                    card.bounds = CGRect(origin: .zero, size: target.size)
                    card.center = CGPoint(x: target.midX, y: target.midY)
                } else {
                    card.center = center
                    card.alpha = 0
                }
            }
        }
    }

    func close(_ stack: [Card], from sources: [String: CGRect], hiding backdrop: UIView,
               toward shelf: CGRect, seriesImage: UIImage?) async {
        let placed = stack.compactMap { volume -> HonbakoVolumeStackCardView? in
            guard let source = sources[volume.key] else { return nil }
            let card = HonbakoVolumeStackCardView(image: volume.image)
            card.frame = source
            card.restShadowPath()
            overlay.insertSubview(card, at: 0)
            return card
        }
        guard let top = placed.first else { return }
        top.show(seriesImage, animated: true, duration: Self.closing.duration * 0.6)
        for card in placed { card.arc(duration: Self.closing.duration) }
        await Self.animate(Self.closing, cards: placed) {
            backdrop.alpha = 0
            for card in placed {
                card.bounds = CGRect(origin: .zero, size: shelf.size)
                card.center = CGPoint(x: shelf.midX, y: shelf.midY)
                if card !== top { card.alpha = 0 }
            }
        }
    }

    private static func animate(_ spring: HonbakoMotion.Spring, cards: [HonbakoVolumeStackCardView],
                                _ changes: @escaping () -> Void) async {
        await withCheckedContinuation { continuation in
            UIView.animate(withDuration: spring.currentDuration, delay: 0, usingSpringWithDamping: spring.damping,
                           initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: changes) { _ in
                continuation.resume()
            }
            for card in cards { card.followBoundsWithShadowPath(spring) }
        }
    }
}

final class HonbakoVolumeStackCardView: UIView {
    private let cover = UIImageView()

    init(image: UIImage?) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 1.5
        layer.shadowOpacity = 0.18
        cover.image = image
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.backgroundColor = .secondarySystemFill
        cover.frame = bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(cover)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func arc(duration: TimeInterval) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let rest: [(String, Any)] = [("shadowOffset", NSValue(cgSize: CGSize(width: 0, height: 1))),
                                     ("shadowRadius", 1.5), ("shadowOpacity", Float(0.18))]
        let lifted: [String: Any] = ["shadowOffset": NSValue(cgSize: CGSize(width: 0, height: 12)),
                                     "shadowRadius": 14.0, "shadowOpacity": Float(0.32)]
        for (key, value) in rest {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = [value, lifted[key] as Any, value]
            animation.keyTimes = [0, 0.4, 1]
            animation.duration = duration
            animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            layer.add(animation, forKey: key)
        }
    }

    func restShadowPath() {
        layer.shadowPath = CGPath(rect: bounds, transform: nil)
    }

    func followBoundsWithShadowPath(_ spring: HonbakoMotion.Spring) {
        let from = layer.presentation()?.shadowPath ?? layer.shadowPath
        let to = CGPath(rect: bounds, transform: nil)
        layer.shadowPath = to
        guard let from, from.boundingBox != to.boundingBox else { return }
        let animation = CASpringAnimation(keyPath: "shadowPath")
        if let size = (layer.animation(forKey: "bounds.size") ?? layer.animation(forKey: "bounds")) as? CASpringAnimation {
            animation.mass = size.mass
            animation.stiffness = size.stiffness
            animation.damping = size.damping
            animation.initialVelocity = size.initialVelocity
            animation.duration = size.duration
            animation.beginTime = size.beginTime
            animation.speed = size.speed
            animation.timeOffset = size.timeOffset
            animation.timingFunction = size.timingFunction
        } else {
            let natural = 4.6 / max(0.01, spring.damping * spring.currentDuration)
            animation.mass = 1
            animation.stiffness = natural * natural
            animation.damping = 2 * spring.damping * natural
            animation.duration = spring.currentDuration
        }
        animation.fromValue = from
        animation.toValue = to
        animation.fillMode = .backwards
        layer.add(animation, forKey: "shadowPath")
    }

    func show(_ image: UIImage?, animated: Bool, duration: TimeInterval = 0.22) {
        guard let image, image !== cover.image else { return }
        if animated, cover.image != nil {
            UIView.transition(with: cover, duration: duration, options: .transitionCrossDissolve) { self.cover.image = image }
        } else {
            cover.image = image
        }
    }
}
