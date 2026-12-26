import SwiftUI

struct HonbakoShelfBookLabels: View {
    let book: HonbakoBook
    var publication: HonbakoPublication?
    var awaitsDetails = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var detail: String? {
        if let publication { return publication.summary() }
        return awaitsDetails ? book.publicationSummary : book.shelfDetail
    }

    private var progress: Double? {
        guard book.finishedReadingAt == nil, let progress = book.readShare, progress > 0 else { return nil }
        return min(1, progress)
    }

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: book.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(isLarge ? 3 : 1)
            Text(verbatim: detail ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(isLarge ? 2 : 1)
                .contentTransition(.opacity)
            HonbakoShelfProgressBar(value: progress)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct HonbakoShelfProgressBar: View {
    static let height: CGFloat = 4
    static let least = 0.03
    let value: Double?

    var body: some View {
        if let value {
            Capsule()
                .fill(Color(uiColor: .tertiarySystemFill))
                .overlay(alignment: .leading) {
                    HonbakoAccentFill(Capsule())
                        .scaleEffect(x: min(1, max(Self.least, value)), anchor: .leading)
                }
                .frame(height: Self.height)
        } else {
            Color.clear.frame(height: Self.height)
        }
    }
}
