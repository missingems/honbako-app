import SwiftUI

struct HonbakoLibraryLoadingView: View {
    let outline: HonbakoLibraryShelfOutline?
    let columns: [GridItem]
    let availableSize: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var labelsHeight: CGFloat = 52

    private var screenfulCount: Int {
        let count = max(1, columns.count)
        let width = max(1, (availableSize.width - HonbakoVolumeGridLayout.margin * 2) / CGFloat(count))
        let height = width / CGFloat(HonbakoGridBookPose.coverAspect) + 8 + labelsHeight
        return count * max(1, Int(ceil(availableSize.height / (height + HonbakoVolumeGridLayout.rowSpacing))))
    }

    private var shownCount: Int { min(outline?.bookCount ?? 0, screenfulCount) }

    var body: some View {
        let shown = shownCount
        if shown > 0 {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                LazyVGrid(columns: columns, alignment: .leading, spacing: HonbakoVolumeGridLayout.rowSpacing) {
                    cards(shown, phase: phase)
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading library")
            .accessibilityIdentifier("Honbako.Library.Loading")
        }
    }

    private func cards(_ count: Int, phase: Double) -> some View {
        ForEach(0..<count, id: \.self) { place in
            let isShort = outline?.isHardback(place) == true && !dynamicTypeSize.isAccessibilitySize
            VStack(alignment: .leading, spacing: 8) {
                HonbakoLibraryLoadingCard(shimmerPhase: reduceMotion ? nil : phase)
                    .aspectRatio(CGFloat(HonbakoGridBookPose.coverAspect) / (isShort ? 1 - HonbakoShelfBook.clothShare : 1), contentMode: .fit)
                HonbakoLibraryLoadingLabels()
            }
        }
    }
}

private struct HonbakoLibraryLoadingLabels: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Placeholder title")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: "Chapter 00")
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Capsule()
                .fill(Color(uiColor: .secondarySystemFill))
                .frame(height: HonbakoShelfProgressBar.height)
        }
        .redacted(reason: .placeholder)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
