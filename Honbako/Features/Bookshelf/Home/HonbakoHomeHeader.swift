import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class HonbakoHomeHeader {
    enum Grid: Hashable {
        case shelf, results
        case source(String)
    }

    @MainActor
    @Observable
    final class Place {
        fileprivate(set) var titleOpacity = 1.0
        fileprivate(set) var isUnderHeader = false
        @ObservationIgnored fileprivate var top: CGFloat?
    }

    static let reach: CGFloat = 200

    var titleHeight: CGFloat = 60 { didSet { if titleHeight != oldValue { settle() } } }
    var hasTitle = true { didSet { if hasTitle != oldValue { settle() } } }
    var pinnedHeight: CGFloat = 56
    @ObservationIgnored var gridTop: CGFloat = 0 { didSet { if gridTop != oldValue { settle() } } }
    private(set) var drop: CGFloat = 0
    private(set) var showsBarTitle = false
    @ObservationIgnored private var places: [Grid: Place] = [:]
    @ObservationIgnored private var shown = Grid.shelf

    init() { settle() }

    private var travel: CGFloat { hasTitle ? titleHeight : 0 }
    private func scrolled(_ place: Place) -> CGFloat { place.top.map { gridTop - $0 } ?? 0 }

    private func hasGone(_ scrolled: CGFloat) -> Bool { scrolled > travel * 0.8 }

    func place(of grid: Grid) -> Place {
        if let place = places[grid] { return place }
        let place = Place()
        places[grid] = place
        return place
    }
    func titleOpacity(of grid: Grid) -> Double { place(of: grid).titleOpacity }
    func isUnderHeader(_ grid: Grid) -> Bool { place(of: grid).isUnderHeader }

    func moved(_ grid: Grid, to top: CGFloat?) {
        let place = place(of: grid)
        guard place.top != top else { return }
        place.top = top
        settle(place)
        if grid == shown { settleShown() }
    }

    func show(_ grid: Grid) {
        guard shown != grid else { return }
        shown = grid
        settleShown()
    }

    private func settle() {
        places.values.forEach(settle)
        settleShown()
    }

    private func settle(_ place: Place) {
        let scrolled = scrolled(place)
        let opacity = min(1, max(0, 1 - (scrolled - titleHeight * 0.3) / max(1, titleHeight * 0.5)))
        let isUnder = hasGone(scrolled)
        if place.titleOpacity != opacity { place.titleOpacity = opacity }
        if place.isUnderHeader != isUnder { place.isUnderHeader = isUnder }
    }

    private func settleShown() {
        let scrolled = scrolled(place(of: shown))
        let drop = max(0, travel - scrolled), names = hasGone(scrolled)
        if self.drop != drop { self.drop = drop }
        if showsBarTitle != names { showsBarTitle = names }
    }
}

struct HonbakoGridTitle {
    let header: HonbakoHomeHeader
    let grid: HonbakoHomeHeader.Grid
    let title: String
    var sort: AnyView?
}

extension EnvironmentValues {
    @Entry var honbakoGridTitle: HonbakoGridTitle?
}

struct HonbakoGridTitleRow: View {
    static let room: CGFloat = 64
    @Environment(\.honbakoGridTitle) private var title

    var body: some View {
        HonbakoScrollMark { top in title.map { $0.header.moved($0.grid, to: top) } }
            .frame(height: 0)
            .accessibilityHidden(true)
        if let title, title.header.hasTitle {
            HStack(spacing: 12) {
                Text(verbatim: title.title)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("Honbako.Home.Title")
                Spacer(minLength: 0)
                title.sort
            }
            .frame(minHeight: 48)
            .padding(.horizontal, HonbakoVolumeGridLayout.margin)
            .padding(.bottom, 6)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { title.header.titleHeight = $0 }
            .modifier(HonbakoTitleFade(place: title.header.place(of: title.grid)))
            .offset(y: -title.header.pinnedHeight)
        }
    }
}

private struct HonbakoTitleFade: ViewModifier {
    let place: HonbakoHomeHeader.Place

    func body(content: Content) -> some View { content.opacity(place.titleOpacity) }
}

private struct HonbakoHeaderDrop: ViewModifier {
    let header: HonbakoHomeHeader

    func body(content: Content) -> some View { content.offset(y: header.drop) }
}

private struct HonbakoScrollMark: UIViewRepresentable {
    let moved: (CGFloat) -> Void

    func makeUIView(context: Context) -> Mark { Mark() }
    func updateUIView(_ mark: Mark, context: Context) {
        mark.moved = moved
        mark.report()
    }

    final class Mark: UIView {
        var moved: ((CGFloat) -> Void)?
        private var scrolling: NSKeyValueObservation?
        private var last: CGFloat?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            scrolling = nil
            guard window != nil else { return }
            let scroll = sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first
            scrolling = scroll?.observe(\.contentOffset) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        func report() {
            guard window != nil else { return }
            let top = max(-HonbakoHomeHeader.reach, convert(CGPoint.zero, to: nil).y)
            guard top != last else { return }
            last = top
            moved?(top)
        }
    }
}

private struct HonbakoGridUnderHeader: ViewModifier {
    @Environment(\.honbakoGridTitle) private var title

    func body(content: Content) -> some View {
        let isUnder = title.map { $0.header.place(of: $0.grid).isUnderHeader } ?? false
        content.honbakoSoftTopEdge(isHidden: !isUnder)
    }
}

extension View {
    func honbakoGoesUnderHeader() -> some View { modifier(HonbakoGridUnderHeader()) }
}

struct HonbakoHomeHeaderBar<Content: View>: View {
    let header: HonbakoHomeHeader
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background { if !HonbakoSystemLooks.hasGlass { HonbakoHeaderBlur(isShown: header.showsBarTitle) } }
            .modifier(HonbakoHeaderDrop(header: header))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                header.pinnedHeight = frame.height
                header.gridTop = frame.maxY
            }
    }
}

struct HonbakoBarTitle: View {
    let header: HonbakoHomeHeader
    let title: String

    var body: some View {
        let shows = header.showsBarTitle
        Text(verbatim: title)
            .font(.headline)
            .lineLimit(1)
            .opacity(shows ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: shows)
            .accessibilityHidden(!shows)
    }
}

struct HonbakoGridStandIn<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    HonbakoGridTitleRow()
                    content
                        .frame(maxWidth: .infinity,
                               minHeight: max(0, geometry.size.height - HonbakoGridTitleRow.room - HonbakoVolumeGridLayout.topMargin * 2))
                        .padding(.top, HonbakoVolumeGridLayout.topMargin)
                }
            }
            .honbakoGoesUnderHeader()
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
