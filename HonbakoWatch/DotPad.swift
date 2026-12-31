import SwiftUI

struct DotPad: View {
    let page: Int, pages: Int
    let isWrittenOn: Bool
    var touch: CGPoint?
    var turn: Turn?
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.isLuminanceReduced) private var isDimmed

    struct Turn: Equatable {
        var isLeft: Bool
        var at: CGPoint
        var began = Date.now
        static let lasts: TimeInterval = 0.55
    }

    static let pitch: CGFloat = 8

    var body: some View {
        TimelineView(.animation(paused: isDimmed || turn == nil)) { time in
            Canvas { context, size in draw(in: &context, size: size, at: time.date) }
        }
        .background(.black)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, at time: Date) {
        let across = Int(size.width / Self.pitch), down = Int(size.height / Self.pitch)
        let left = (size.width - CGFloat(across - 1) * Self.pitch) / 2, top = (size.height - CGFloat(down - 1) * Self.pitch) / 2
        let bar = Double(across - 8), share = pages > 0 ? Double(page) / Double(pages) : 0
        let wave = turn.flatMap { turn -> (Turn, Double)? in
            let part = time.timeIntervalSince(turn.began) / Turn.lasts
            return isStill || isDimmed || part < 0 || part > 1 ? nil : (turn, part)
        }
        for row in 0..<down {
            for column in 0..<across {
                let point = CGPoint(x: left + CGFloat(column) * Self.pitch, y: top + CGFloat(row) * Self.pitch)
                var light = isDimmed ? 0.1 : 0.2, radius = 1.3
                if page > 0, row == down - 4, column >= 4, column < across - 4 {
                    let isRead = Double(column - 4) < max(1, (share * bar).rounded())
                    (light, radius) = (isRead ? 0.75 : 0.3, 1.8)
                } else if isWrittenOn {
                    light *= 1 - 0.85 * max(0, 1 - hypot((point.x - size.width / 2) / 80, (point.y - size.height / 2) / 56))
                }
                if let touch {
                    let near = max(0, 1 - hypot(point.x - touch.x, point.y - touch.y) / 52)
                    light = min(1, light + near * 0.8)
                    radius += near * 1.7
                }
                if let (turn, part) = wave {
                    let reach = hypot(point.x - turn.at.x, point.y - turn.at.y) / max(size.width, 1)
                    let glow = max(0, 1 - abs(reach - part * 1.3) / 0.16) * (1 - part)
                    light = min(1, light + glow * 0.7)
                    radius += glow * 1.2
                }
                let dot = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(light)))
            }
        }
    }
}

struct PageNumber: View {
    let page: Int
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        Text(page, format: .number.grouping(.never))
            .font(.system(size: 72, weight: .regular, design: .serif)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5)
            .contentTransition(.numericText(value: Double(page)))
            .opacity(isDimmed ? 0.7 : 1)
            .animation(.snappy(duration: 0.3), value: page)
            .allowsHitTesting(false)
    }
}
