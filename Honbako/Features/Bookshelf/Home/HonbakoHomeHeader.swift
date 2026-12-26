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
    let title: (name: String, width: CGFloat)?
    @ViewBuilder let content: Content

    private var isScrolled: Bool { header.scrolled.contains(grid) }

    var body: some View {
        VStack(spacing: 0) {
            if let title {
                Color.clear.frame(height: 0)
                    .overlay(alignment: .topLeading) { HonbakoPadTitle(title: title.name, isSmall: isScrolled, width: title.width) }
            }
            content
        }
        .frame(maxWidth: .infinity)
        .background { if !HonbakoSystemLooks.hasGlass { HonbakoHeaderBlur(isShown: isScrolled) } }
    }
}

private struct HonbakoPadTitle: View {
    private static let row = (height: CGFloat(44), above: CGFloat(54))
    let title: String
    let isSmall: Bool
    let width: CGFloat

    var body: some View {
        Text(verbatim: title)
            .font(.system(size: 34, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.identity)
            .transaction(value: title) { $0.animation = nil }
            .frame(width: max(80, width), height: Self.row.height, alignment: .leading)
            .scaleEffect(isSmall ? 0.55 : 1, anchor: .leading)
            .animation(.easeInOut(duration: 0.2), value: isSmall)
            .padding(.leading, HonbakoVolumeGridLayout.margin)
            .offset(y: -Self.row.above)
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
