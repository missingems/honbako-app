import SwiftUI

struct HonbakoShowcaseRow: View {
    let item: HonbakoShowcaseItem
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            if !typeSize.isAccessibilitySize { HonbakoShowcaseIcon(symbol: item.symbol, hue: item.hue) }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                if !item.summary.isEmpty {
                    Text(item.summary.namingThisDevice)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 4)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

struct HonbakoShowcaseCard: View {
    let items: [HonbakoShowcaseItem]
    let open: (HonbakoShowcaseItem) -> Void
    @Environment(\.displayScale) private var displayScale
    @Environment(\.honbakoRowScroll) private var scroll

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(.separator).frame(height: 1 / displayScale)
                }
                Button {
                    if scroll?.tookTheFinger != true { open(item) }
                } label: { HonbakoShowcaseRow(item: item) }
                    .buttonStyle(HonbakoShowcaseRowButtonStyle(isScrolling: scroll?.isMoving == true))
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text("Shows how it works"))
                    .accessibilityIdentifier("Honbako.Showcase.Row.\(item.id)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background { HonbakoPaperBackground(surface: .card) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 1 / displayScale)
        }
    }
}

@MainActor @Observable
final class HonbakoRowScroll {
    private(set) var isMoving = false
    @ObservationIgnored private var ended: ContinuousClock.Instant?

    var tookTheFinger: Bool { isMoving || ended.map { .now - $0 < .milliseconds(150) } == true }

    func follow(_ phase: ScrollPhase) {
        let moves = phase == .interacting
        guard moves != isMoving else { return }
        isMoving = moves
        ended = moves ? nil : .now
    }
}

private struct HonbakoRowScrollFollower: ViewModifier {
    @State private var scroll = HonbakoRowScroll()

    func body(content: Content) -> some View {
        content
            .environment(\.honbakoRowScroll, scroll)
            .onScrollPhaseChange { _, phase in scroll.follow(phase) }
    }
}

extension View {
    func honbakoScrollsShowcaseRows() -> some View { modifier(HonbakoRowScrollFollower()) }
}

private extension EnvironmentValues {
    @Entry var honbakoRowScroll: HonbakoRowScroll?
}

private struct HonbakoShowcaseRowButtonStyle: ButtonStyle {
    let isScrolling: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed && !isScrolling ? 0.6 : 1)
    }
}
