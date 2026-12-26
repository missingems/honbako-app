import Observation
import SwiftUI

@MainActor
@Observable
final class HonbakoHomeHeader {
    enum Grid: Hashable {
        case shelf, results
        case source(String)
    }

    private(set) var scrolled: Set<Grid> = []

    func moved(_ grid: Grid, isScrolled: Bool) {
        guard scrolled.contains(grid) != isScrolled else { return }
        if isScrolled { scrolled.insert(grid) } else { scrolled.remove(grid) }
    }
}

struct HonbakoGridPlace {
    let header: HonbakoHomeHeader
    let grid: HonbakoHomeHeader.Grid
}

extension EnvironmentValues {
    @Entry var honbakoGridPlace: HonbakoGridPlace?
}

private struct HonbakoGridUnderHeader: ViewModifier {
    @Environment(\.honbakoGridPlace) private var place

    func body(content: Content) -> some View {
        content
            .honbakoSoftTopEdge()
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
    let title: HonbakoRowTitle?
    @ViewBuilder let content: Content

    private var isScrolled: Bool { header.scrolled.contains(grid) }

    var body: some View {
        VStack(spacing: 0) {
            if let title {
                Color.clear.frame(height: 0)
                    .overlay(alignment: .topLeading) { HonbakoRowTitleView(title: title, isSmall: isScrolled) }
            }
            content
        }
        .frame(maxWidth: .infinity)
        .background { if !HonbakoSystemLooks.hasGlass { HonbakoHeaderBlur(isShown: isScrolled) } }
    }
}

struct HonbakoRowTitle: Equatable {
    let name: String
    let width: CGFloat
    let above: CGFloat
}

private struct HonbakoRowTitleView: View {
    let title: HonbakoRowTitle
    let isSmall: Bool

    var body: some View {
        Text(verbatim: title.name)
            .font(.system(size: 34, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.identity)
            .transaction(value: title.name) { $0.animation = nil }
            .frame(width: max(80, title.width), height: 44, alignment: .leading)
            .scaleEffect(isSmall ? 0.55 : 1, anchor: .leading)
            .animation(.easeInOut(duration: 0.2), value: isSmall)
            .padding(.leading, HonbakoVolumeGridLayout.margin)
            .offset(y: -title.above)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isHeader)
    }
}

struct HonbakoGridStandIn<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - HonbakoVolumeGridLayout.topMargin * 2))
                    .padding(.top, HonbakoVolumeGridLayout.topMargin)
            }
            .honbakoGoesUnderHeader()
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
