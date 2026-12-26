@testable import Honbako
import CoreGraphics
import Observation
import Testing

@MainActor
@Suite("The title and chips over the grids") struct HonbakoHomeHeaderTests {
    private func header() -> HonbakoHomeHeader {
        let header = HonbakoHomeHeader()
        header.titleHeight = 54
        header.pinnedHeight = 56
        header.gridTop = 80
        header.moved(.shelf, to: 80)
        header.moved(.source("a"), to: 80)
        return header
    }

    @Test("The chips come up behind the title and stay at the top")
    func pins() {
        let header = header()
        #expect(header.drop == 54 && header.titleOpacity(of: .shelf) == 1 && !header.showsBarTitle)
        header.moved(.shelf, to: 60)
        #expect(header.drop == 34, "As far as the grid has gone")
        #expect(!header.isUnderHeader(.shelf), "No soft edge over the title")
        header.moved(.shelf, to: 26)
        #expect(header.drop == 0 && header.titleOpacity(of: .shelf) == 0 && header.showsBarTitle)
        header.moved(.shelf, to: -200)
        #expect(header.drop == 0 && header.showsBarTitle && header.isUnderHeader(.shelf), "Pinned, however far")
    }

    @Test("Pulled down, the chips go with the title, refreshing or not")
    func pulls() {
        let header = header()
        header.moved(.shelf, to: 140)
        #expect(header.drop == 114 && header.titleOpacity(of: .shelf) == 1)
    }

    @Test("Another grid has its own place, and the one left keeps its title gone while it fades")
    func changesGrids() {
        let header = header()
        header.moved(.shelf, to: -200)
        header.show(.source("a"))
        #expect(header.drop == 54, "The new grid stands at its top, title and all")
        #expect(header.titleOpacity(of: .shelf) == 0 && header.isUnderHeader(.shelf) && !header.isUnderHeader(.source("a")))
        header.moved(.source("a"), to: -100)
        header.show(.source("b"))
        #expect(header.drop == 54 && header.titleOpacity(of: .source("a")) == 0)
        header.show(.shelf)
        #expect(header.drop == 0, "Back where the shelf was left")
    }

    private func announces(_ header: HonbakoHomeHeader, _ grid: HonbakoHomeHeader.Grid, during change: () -> Void) -> Bool {
        final class Heard: @unchecked Sendable { var value = false }
        let heard = Heard()
        withObservationTracking {
            _ = (header.drop, header.showsBarTitle, header.titleOpacity(of: grid), header.isUnderHeader(grid))
        } onChange: { heard.value = true }
        change()
        return heard.value
    }

    @Test("Once the title has gone, a scroll announces nothing")
    func quietWhilePinned() {
        let header = header()
        #expect(announces(header, .shelf) { header.moved(.shelf, to: 60) }, "The title is on its way")
        header.moved(.shelf, to: 10)
        #expect(header.titleOpacity(of: .shelf) == 0 && header.showsBarTitle)
        #expect(!announces(header, .shelf) { for top in stride(from: 9, through: -200, by: -1) { header.moved(.shelf, to: CGFloat(top)) } })
        #expect(!announces(header, .shelf) { for top in 80..<200 { header.moved(.source("a"), to: CGFloat(top)) } },
                "Nor does a grid that isn't on screen")
        #expect(announces(header, .shelf) { header.moved(.shelf, to: 40) }, "The title comes again on the way back")
    }

    @Test("The header follows a title that changes its height, and chips that change their place")
    func followsLayout() {
        let header = header()
        header.titleHeight = 90
        #expect(header.drop == 90)
        header.gridTop = 100
        #expect(header.drop == 70 && !header.showsBarTitle)
        header.gridTop = 184
        #expect(header.drop == 0 && header.showsBarTitle)
    }

    @Test("With the search field in the title's place the row never moves")
    func searches() {
        let header = header()
        header.hasTitle = false
        #expect(header.drop == 0)
        header.moved(.shelf, to: 60)
        #expect(header.drop == 0 && header.showsBarTitle)
    }
}
