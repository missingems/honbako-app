import SwiftUI

struct HonbakoPanelClueView: View {
    static let seenKey = "Honbako.PanelClue.Seen.v1"

    let readsRightToLeft: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var panel = 0
    @State private var tapping: Side?

    enum Side { case next, back }

    static let steps: [(side: Side, panel: Int)] = [(.next, 1), (.next, 2), (.back, 1), (.back, 0)]

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                zone(readsRightToLeft ? .next : .back, onLeft: true).frame(width: geometry.size.width / 3)
                middle(in: geometry.size).frame(width: geometry.size.width / 3)
                zone(readsRightToLeft ? .back : .next, onLeft: false).frame(width: geometry.size.width / 3)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(.black.opacity(0.74))
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.spoken(readsRightToLeft: readsRightToLeft)))
        .accessibilityIdentifier("Honbako.Reader.PanelClue")
        .task { await play() }
    }

    private func zone(_ side: Side, onLeft: Bool) -> some View {
        let active = tapping == side
        return VStack(spacing: 18) {
            ZStack {
                Circle().fill(.white.opacity(active ? 0.28 : 0)).frame(width: 92, height: 92)
                    .scaleEffect(active ? 1 : 0.4)
                Image(systemName: "hand.tap.fill").font(.system(size: 44))
                    .scaleEffect(active ? 0.86 : 1)
            }
            .frame(height: 92)
            VStack(spacing: 6) {
                Image(systemName: onLeft ? "arrow.left" : "arrow.right").font(.title2.weight(.semibold))
                Text(side == .next ? "Next Panel" : "Previous Panel").font(.headline).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .opacity(tapping == nil || active ? 1 : 0.6)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(.white.opacity(active ? 0.2 : 0.08))
                .strokeBorder(.white.opacity(active ? 0.7 : 0.3), lineWidth: 1.5)
        }
        .padding(12)
    }

    private func middle(in size: CGSize) -> some View {
        VStack(spacing: 24) {
            HonbakoPanelCluePage(panel: panel, readsRightToLeft: readsRightToLeft)
                .frame(width: min(150, size.width / 3 - 24), height: min(150, size.width / 3 - 24) * 1.45)
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.right.and.arrow.up.left").font(.title2.weight(.semibold))
                Text("Pinch to see the whole page").font(.subheadline).multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 6)
    }

    private func play() async {
        guard !reduceMotion else { return }
        do {
            try await Task.sleep(for: .seconds(0.7))
            while true {
                for step in Self.steps {
                    withAnimation(.easeOut(duration: 0.18)) { tapping = step.side }
                    try await Task.sleep(for: .seconds(0.2))
                    withAnimation(.smooth(duration: 0.5)) { panel = step.panel }
                    try await Task.sleep(for: .seconds(0.25))
                    withAnimation(.easeOut(duration: 0.3)) { tapping = nil }
                    try await Task.sleep(for: .seconds(0.75))
                }
            }
        } catch {}
    }

    static func spoken(readsRightToLeft: Bool) -> String {
        readsRightToLeft
            ? String(localized: "Tap the left side for the next panel and the right side for the previous one. Pinch to see the whole page.")
            : String(localized: "Tap the right side for the next panel and the left side for the previous one. Pinch to see the whole page.")
    }
}

struct HonbakoPanelCluePage: View {
    let panel: Int
    let readsRightToLeft: Bool

    static func panels(readsRightToLeft: Bool) -> [CGRect] {
        let near = CGRect(x: 0.54, y: 0.06, width: 0.4, height: 0.42), far = CGRect(x: 0.06, y: 0.06, width: 0.44, height: 0.42)
        return [readsRightToLeft ? near : far, readsRightToLeft ? far : near, CGRect(x: 0.06, y: 0.52, width: 0.88, height: 0.42)]
    }

    var body: some View {
        GeometryReader { geometry in
            let rects = Self.panels(readsRightToLeft: readsRightToLeft).map {
                CGRect(x: $0.minX * geometry.size.width, y: $0.minY * geometry.size.height,
                       width: $0.width * geometry.size.width, height: $0.height * geometry.size.height)
            }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white)
                ForEach(rects.indices, id: \.self) { index in
                    let rect = rects[index]
                    RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.88))
                        .strokeBorder(.black.opacity(0.75), lineWidth: 1.5)
                        .overlay { Text(verbatim: "\(index + 1)").font(.title2.bold()).foregroundStyle(.black.opacity(0.75)) }
                        .frame(width: rect.width, height: rect.height)
                        .opacity(index == panel ? 1 : 0.4)
                        .offset(x: rect.minX, y: rect.minY)
                }
                let focus = rects[min(max(0, panel), rects.count - 1)].insetBy(dx: -4, dy: -4)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(HonbakoPalette.accent, lineWidth: 4)
                    .frame(width: focus.width, height: focus.height)
                    .offset(x: focus.minX, y: focus.minY)
            }
        }
        .accessibilityHidden(true)
    }
}
