import SwiftUI

struct Marquee: View {
    let text: String
    var alignment: Alignment = .leading
    @State private var length: CGFloat = 0
    @State private var room: CGFloat = 0
    @State private var began = Date.now
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.isLuminanceReduced) private var isDimmed

    private static let gap: CGFloat = 32, pace: CGFloat = 28, rest: TimeInterval = 1.6

    init(_ text: String, alignment: Alignment = .leading) {
        self.text = text
        self.alignment = alignment
    }

    private var runs: Bool { room > 0 && length > room + 0.5 && !isStill && !isDimmed }

    var body: some View {
        Text(text).lineLimit(1)
            .opacity(runs ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: alignment)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .background {
                Text(text).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { length = $0 }
            }
            .overlay(alignment: .leading) { if runs { line } }
            .onChange(of: text) { began = .now }
            .onAppear { began = .now }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
    }

    private var line: some View {
        TimelineView(.animation) { time in
            let shift = Self.shift(at: time.date.timeIntervalSince(began), length: length)
            HStack(spacing: Self.gap) {
                Text(text)
                Text(text)
            }
            .lineLimit(1).fixedSize()
            .offset(x: -shift)
            .frame(width: room, alignment: .leading)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(1 - min(1, shift / 8)), .black], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                }
            }
        }
    }

    static func shift(at time: TimeInterval, length: CGFloat) -> CGFloat {
        let round = length + gap, lasts = rest + round / pace
        return max(0, CGFloat(max(0, time).truncatingRemainder(dividingBy: lasts) - rest) * pace)
    }
}
