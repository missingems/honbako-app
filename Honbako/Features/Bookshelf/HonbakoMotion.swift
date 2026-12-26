import UIKit
#if DEBUG
import os
#endif

enum HonbakoMotion {
    struct Spring {
        let duration: TimeInterval
        let damping: CGFloat
        var reducedDuration: TimeInterval = 0.15

        var currentDuration: TimeInterval {
            UIAccessibility.isReduceMotionEnabled ? reducedDuration : duration
        }

        @MainActor
        func animate(options: UIView.AnimationOptions = [.beginFromCurrentState], _ animations: @escaping () -> Void,
                     completion: ((Bool) -> Void)? = nil) {
            UIView.animate(withDuration: currentDuration, delay: 0, usingSpringWithDamping: damping,
                           initialSpringVelocity: 0, options: options, animations: animations, completion: completion)
        }
    }

    static let lift = Spring(duration: 0.52, damping: 0.84)
    static let settle = Spring(duration: 0.5, damping: 0.92)

    struct Fade {
        let duration: TimeInterval
        let reducedDuration: TimeInterval
        var currentDuration: TimeInterval {
            UIAccessibility.isReduceMotionEnabled ? reducedDuration : duration
        }
    }

    static let fade = Fade(duration: 0.18, reducedDuration: 0.1)

    enum Book {
        static let response = 0.4
        static let omega = 2 * Double.pi / response
        static let closingRate = 1.2
        static let restThreshold = 0.002
        static let reducedDuration: TimeInterval = 0.18

        static func settleDuration(closing: Bool) -> TimeInterval {
            var x = 8.0
            for _ in 0..<8 {
                let value = (1 + x) * exp(-x) - restThreshold
                let slope = -x * exp(-x)
                x -= value / slope
            }
            return x / omega / (closing ? closingRate : 1)
        }
    }
}

#if DEBUG
enum HonbakoMotionSignpost {
    static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "Honbako",
                                         category: .pointsOfInterest)

    static func begin(_ name: StaticString) -> OSSignpostIntervalState {
        signposter.beginInterval(name, id: signposter.makeSignpostID())
    }

    static func end(_ name: StaticString, _ state: OSSignpostIntervalState) {
        signposter.endInterval(name, state)
    }

    static func event(_ name: StaticString) {
        signposter.emitEvent(name)
    }
}
#endif
