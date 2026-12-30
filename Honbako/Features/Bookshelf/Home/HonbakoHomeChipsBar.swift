import SwiftUI

struct HonbakoHomeChipsBar: View, Equatable {
    let chips: [HonbakoHomeChip]
    let selectionID: String
    let select: (HonbakoHomeChip) -> Void
    @State private var hinge: ClosedRange<CGFloat>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var longestTitle: CGFloat = 200

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.selectionID == other.selectionID && one.chips == other.chips
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HonbakoGlassGroup {
                    HonbakoPillRow(spacing: 8, hinge: hinge.map { $0.lowerBound - Self.margin...$0.upperBound - Self.margin }) {
                        ForEach(chips) { chip in
                            pill(chip).id(chip.id)
                        }
                    }
                    .padding(.horizontal, Self.margin)
                    .padding(.vertical, 6)
                }
            }
            .scrollIndicators(.hidden)
            .honbakoHidesScrollEdges()
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: selectionID) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { scroll.scrollTo(selectionID) }
            }
            .onChange(of: hinge) { scroll.scrollTo(selectionID) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: ClosedRange<CGFloat>?.self) { Self.hinge(in: $0) } action: { hinge = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chips.contains { $0.tagName != nil } ? Text("Library, Tags and Sources") : Text("Library and Sources"))
        .accessibilityIdentifier("Honbako.Home.Chips")
    }

    @ViewBuilder func pill(_ chip: HonbakoHomeChip) -> some View {
        if case .site(let site) = chip { sitePill(chip, site) } else { plainPill(chip) }
    }

    private func sitePill(_ chip: HonbakoHomeChip, _ site: HonbakoHomeSite) -> some View {
        let isSelected = chip.id == selectionID
        return HStack(spacing: 0) {
            Button { select(chip) } label: {
                inked(title(chip), isSelected: isSelected)
                    .padding(.leading, 16).padding(.trailing, 5)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(verbatim: site.language?.name ?? ""))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(hint(for: chip))
            .accessibilityIdentifier("Honbako.Home.Chip.\(chip.id)")
            Menu {
                ForEach(site.languages) { language in
                    Toggle(isOn: Binding(get: { language.key == site.key }, set: { _ in select(.site(site.read(in: language))) })) {
                        Text(verbatim: language.name)
                    }
                }
            } label: {
                inked(Image(systemName: "chevron.down").font(.caption.weight(.bold)), isSelected: isSelected)
                    .padding(.leading, 5).padding(.trailing, 15)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Language")
            .accessibilityValue(Text(verbatim: site.language?.name ?? ""))
            .accessibilityIdentifier("Honbako.Home.Language.\(chip.id)")
        }
        .background { fill(isSelected: isSelected) }
        .animation(.easeInOut(duration: 0.2), value: isSelected)
        .honbakoCapsuleGlass()
    }

    private func inked(_ print: some View, isSelected: Bool) -> some View {
        print.foregroundStyle(Color.primary).opacity(isSelected ? 0 : 1)
            .overlay { print.foregroundStyle(.white).opacity(isSelected ? 1 : 0).accessibilityHidden(true) }
    }

    private func fill(isSelected: Bool) -> some View {
        HonbakoAccentFill(Capsule(), palette: HonbakoPalette.actionUIColor).padding(-0.75).opacity(isSelected ? 1 : 0)
    }

    private func plainPill(_ chip: HonbakoHomeChip) -> some View {
        let isSelected = chip.id == selectionID
        return Button { select(chip) } label: {
            inked(title(chip), isSelected: isSelected)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background { fill(isSelected: isSelected) }
            .contentShape(.capsule)
            .animation(.easeInOut(duration: 0.2), value: isSelected)
        }
        .buttonStyle(.plain)
        .honbakoCapsuleGlass()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(hint(for: chip))
        .accessibilityIdentifier("Honbako.Home.Chip.\(chip.id)")
    }

    @ViewBuilder private func title(_ chip: HonbakoHomeChip) -> some View {
        HonbakoCappedWidth(maxWidth: longestTitle) {
            Text(verbatim: chip.title).truncationMode(chip.sourceKey == nil ? .tail : .middle)
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func hint(for chip: HonbakoHomeChip) -> Text {
        switch chip {
        case .library: Text("Shows every book in your library.")
        case .tag: Text("Shows only your books with this tag.")
        case .source, .site: Text("Shows books from this source.")
        }
    }

    private static let margin = HonbakoVolumeGridLayout.margin

    nonisolated static func hinge(in geometry: GeometryProxy) -> ClosedRange<CGFloat>? {
        guard #available(iOS 27.1, *) else { return nil }
        let folds = geometry.reservedRegions(kind: .division, options: [], layoutDirectionBehavior: .mirrors)
            .filter { $0.isActive && $0.frame.width > 0 }
        return hinge(width: geometry.size.width, folds: folds.map { $0.frame.minX...$0.frame.maxX })
    }

    nonisolated static func hinge(width: CGFloat, folds: [ClosedRange<CGFloat>], minimum: CGFloat = 160) -> ClosedRange<CGFloat>? {
        guard let fold = folds.min(by: { $0.lowerBound < $1.lowerBound }),
              fold.lowerBound >= minimum, width - fold.upperBound >= minimum else { return nil }
        let columns = HonbakoVolumeGridLayout(width: width, hasFold: true, fold: fold).columns
        var place = HonbakoVolumeGridLayout.margin
        for column in columns {
            if place >= fold.upperBound { return fold.lowerBound...place }
            place += column.width + column.spacing
        }
        return fold
    }
}

struct HonbakoPillRow: Layout {
    let spacing: CGFloat
    var hinge: ClosedRange<CGFloat>?

    static func places(of widths: [CGFloat], spacing: CGFloat, hinge: ClosedRange<CGFloat>?) -> [CGFloat] {
        var next: CGFloat = 0
        return widths.map { width in
            if let hinge, next < hinge.upperBound, next + width > hinge.lowerBound { next = hinge.upperBound }
            defer { next += width + spacing }
            return next
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let places = Self.places(of: sizes.map(\.width), spacing: spacing, hinge: hinge)
        return CGSize(width: (places.last ?? 0) + (sizes.last?.width ?? 0), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let places = Self.places(of: sizes.map(\.width), spacing: spacing, hinge: hinge)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + places[index], y: bounds.midY), anchor: .leading, proposal: .unspecified)
        }
    }
}

struct HonbakoCappedWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let natural = subview.sizeThatFits(.unspecified)
        let width = min(natural.width, maxWidth, proposal.width ?? .infinity)
        return subview.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
