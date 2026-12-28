import Observation
import SwiftUI

@MainActor
@Observable
final class HonbakoHomeHeader {
    enum Grid: Hashable {
        case shelf, results
        case source(String)
    }

    static let titleHeight: CGFloat = 48

    private(set) var scrolled: Set<Grid> = []
    private(set) var folded: [Grid: CGFloat] = [:]

    func fold(_ grid: Grid, by scroll: CGFloat) {
        let gone = min(max(scroll, 0), Self.titleHeight)
        if folded[grid, default: 0] != gone { folded[grid] = gone }
    }

    func moved(_ grid: Grid, isScrolled: Bool) {
        guard scrolled.contains(grid) != isScrolled else { return }
        if isScrolled { scrolled.insert(grid) } else { scrolled.remove(grid) }
    }
}

struct HonbakoGridPlace {
    let header: HonbakoHomeHeader
    let grid: HonbakoHomeHeader.Grid
    var titleHeight: CGFloat = 0
}

extension EnvironmentValues {
    @Entry var honbakoGridPlace: HonbakoGridPlace?
}

struct HonbakoTitleSettling: ScrollTargetBehavior {
    let height: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context _: TargetContext) {
        target.rect.origin.y = Self.rest(near: target.rect.minY, height: height)
    }

    static func rest(near scroll: CGFloat, height: CGFloat) -> CGFloat {
        guard scroll > 0, scroll < height else { return scroll }
        return scroll < height / 2 ? 0 : height
    }
}

private struct HonbakoGridUnderHeader: ViewModifier {
    @Environment(\.honbakoGridPlace) private var place

    func body(content: Content) -> some View {
        content
            .honbakoSoftTopEdge()
            .contentMargins(.top, place?.titleHeight ?? 0, for: .scrollContent)
            .scrollTargetBehavior(HonbakoTitleSettling(height: place?.titleHeight ?? 0))
            .onScrollGeometryChange(for: CGFloat.self) { [height = place?.titleHeight ?? 0] geometry in
                height == 0 ? 0 : min(max(geometry.contentOffset.y + geometry.contentInsets.top, 0), height)
            } action: { _, scroll in
                if let place, place.titleHeight > 0 { place.header.fold(place.grid, by: scroll) }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, isScrolled in
                if let place { place.header.moved(place.grid, isScrolled: isScrolled) }
            }
    }
}

extension View {
    func honbakoGoesUnderHeader() -> some View { modifier(HonbakoGridUnderHeader()) }
}

struct HonbakoHomeHeaderBar<Content: View>: View {
    let header: HonbakoHomeHeader
    let grid: HonbakoHomeHeader.Grid
    let title: String?
    @ViewBuilder let content: Content

    private var isScrolled: Bool { header.scrolled.contains(grid) }

    var body: some View {
        let left = title == nil ? 0 : HonbakoHomeHeader.titleHeight - header.folded[grid, default: 0]
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .background(alignment: .topLeading) {
                if let title { HonbakoHomeTitle(title: title, left: left) }
            }
            .offset(y: left)
            .background { if !HonbakoSystemLooks.hasGlass { HonbakoHeaderBlur(isShown: isScrolled) } }
    }
}

private struct HonbakoHomeTitle: View {
    let title: String
    let left: CGFloat

    var body: some View {
        Text(verbatim: title)
            .font(.system(size: 34, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: HonbakoHomeHeader.titleHeight, maxHeight: HonbakoHomeHeader.titleHeight, alignment: .leading)
            .padding(.horizontal, HonbakoVolumeGridLayout.margin)
            .opacity(Double((left / HonbakoHomeHeader.titleHeight - 0.35) / 0.65))
            .offset(y: -HonbakoHomeHeader.titleHeight)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHidden(left < 5)
    }
}

struct HonbakoHomeSmallTitle: View {
    let header: HonbakoHomeHeader
    let grid: HonbakoHomeHeader.Grid
    let title: String

    var body: some View {
        let isShown = header.folded[grid, default: 0] >= HonbakoHomeHeader.titleHeight - 4
        let text = Text(verbatim: title).font(.headline).lineLimit(1).fixedSize()
        text.hidden()
            .overlay { if isShown { text.accessibilityAddTraits(.isHeader).transition(.opacity) } }
            .animation(.easeInOut(duration: 0.18), value: isShown)
    }
}

struct HonbakoGridStandIn<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.honbakoGridPlace) private var place

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - HonbakoVolumeGridLayout.topMargin * 2 - (place?.titleHeight ?? 0)))
                    .padding(.top, HonbakoVolumeGridLayout.topMargin)
            }
            .honbakoGoesUnderHeader()
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
