import QuartzCore
import UIKit

@MainActor
final class HonbakoBackSwipes {
    static let shared = HonbakoBackSwipes()
    static let setting = "Reader.backSwipes"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: setting) }
    static let isOffered = HonbakoDeviceModel.isPhoneDuo

    private var swipe = HonbakoBackSwipe()
    private let turns: HonbakoWatchTurns
    private var drag = UInt32.random(in: 1...(.max / 2)), order: UInt32 = 0
    private var last = (travel: 0.0, speed: 0.0)
    private var holding: Task<Void, Never>?

    init(turns: HonbakoWatchTurns = .shared) { self.turns = turns }

    static func turnOn() {
        UserDefaults.standard.set(true, forKey: setting)
        NotificationCenter.default.post(name: .init(setting), object: true)
    }

    nonisolated static let sense: CGFloat = -1

    nonisolated static func place(_ point: CGPoint, readerIn orientation: UIInterfaceOrientation) -> CGPoint {
        let seen = switch orientation {
            case .landscapeLeft: CGPoint(x: point.x, y: -point.y)
            case .portrait: CGPoint(x: -point.y, y: -point.x)
            case .portraitUpsideDown: CGPoint(x: point.y, y: point.x)
            default: CGPoint(x: -point.x, y: point.y)
        }
        return CGPoint(x: seen.x * sense, y: seen.y)
    }

    func touch(_ finger: Int, at point: CGPoint, width: CGFloat, time: TimeInterval) {
        guard Self.isOn, turns.takesHand else { return }
        if !swipe.isSwiping { swipe.turn = max(120, width * 0.4) }
        play(swipe.touch(finger, at: point, time: time))
    }

    func lift(_ finger: Int, time: TimeInterval, isCancelled: Bool = false) {
        play(swipe.lift(finger, time: time, isCancelled: isCancelled))
    }

    func letGo() {
        if swipe.isSwiping { play(.cancelled) }
        swipe = HonbakoBackSwipe()
    }

    private func play(_ step: HonbakoBackSwipe.Step?) {
        switch step {
            case .began(let speed):
                drag += 1
                say(.began, 0, speed)
                hold()
            case .moved(let travel, let speed): say(.moved, travel, speed)
            case .ended(let travel, let speed):
                holding?.cancel()
                say(.ended, travel, speed)
            case .cancelled:
                holding?.cancel()
                say(.cancelled, last.travel, 0)
            case nil: break
        }
    }

    private func say(_ kind: HonbakoWatchMessage.Kind, _ travel: Double, _ speed: Double) {
        order += 1
        last = (travel, speed)
        turns.take(.init(kind: kind, drag: drag, order: order, travel: travel, speed: speed), at: CACurrentMediaTime(),
                   isFromWatch: false)
    }

    private func hold() {
        holding?.cancel()
        holding = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                say(.moved, last.travel, 0)
            }
        }
    }
}

final class HonbakoBackSwipeView: UIView {
    var pose: () -> HonbakoCoverDisplayPose = { .init(orientation: .portrait) }
    private var fingers: [UITouch: Int] = [:]
    private var count = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            count += 1
            fingers[touch] = count
        }
        follow(touches, event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { follow(touches, event) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        follow(touches, event)
        lift(touches, isCancelled: false)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches, isCancelled: true) }

    private func follow(_ touches: Set<UITouch>, _ event: UIEvent?) {
        let orientation = HonbakoWatchTurns.shared.readerOrientation
        let print = pose().printSize(in: bounds.size)
        let width = orientation.isPortrait ? print.height : print.width
        for touch in touches {
            guard let finger = fingers[touch] else { continue }
            for step in event?.coalescedTouches(for: touch) ?? [touch] {
                let upright = Self.upright(step.location(in: self), in: bounds, turned: pose().rotation)
                HonbakoBackSwipes.shared.touch(finger, at: HonbakoBackSwipes.place(upright, readerIn: orientation), width: width, time: step.timestamp)
            }
        }
    }

    private func lift(_ touches: Set<UITouch>, isCancelled: Bool) {
        for touch in touches {
            guard let finger = fingers.removeValue(forKey: touch) else { continue }
            HonbakoBackSwipes.shared.lift(finger, time: touch.timestamp, isCancelled: isCancelled)
        }
    }

    static func upright(_ point: CGPoint, in bounds: CGRect, turned rotation: Double) -> CGPoint {
        CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY).applying(CGAffineTransform(rotationAngle: -rotation))
    }
}

final class HonbakoCoverDisplayWindow: UIWindow {
    override var canBecomeKey: Bool { false }
}
