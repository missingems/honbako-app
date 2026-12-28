@testable import Honbako
import Observation
import Testing

@MainActor
@Suite("The chips over the grids") struct HonbakoHomeHeaderTests {
    @Test("Each grid keeps whether it has scrolled")
    func keepsEach() {
        let header = HonbakoHomeHeader()
        header.moved(.shelf, isScrolled: true)
        header.moved(.source("a"), isScrolled: false)
        #expect(header.scrolled == [.shelf])
        header.moved(.source("a"), isScrolled: true)
        header.moved(.shelf, isScrolled: false)
        #expect(header.scrolled == [.source("a")])
    }

    @Test("A scroll that changes nothing announces nothing")
    func quietWhileScrolled() {
        final class Heard: @unchecked Sendable { var value = false }
        let header = HonbakoHomeHeader(), heard = Heard()
        header.moved(.shelf, isScrolled: true)
        withObservationTracking { _ = header.scrolled } onChange: { heard.value = true }
        header.moved(.shelf, isScrolled: true)
        header.moved(.results, isScrolled: false)
        #expect(!heard.value)
        header.moved(.shelf, isScrolled: false)
        #expect(heard.value)
    }

    @Test("The title folds away with the first of a scroll, and is let be after that")
    func folds() {
        final class Heard: @unchecked Sendable { var value = false }
        let header = HonbakoHomeHeader(), heard = Heard()
        header.fold(.shelf, by: 20)
        #expect(header.folded == [.shelf: 20])
        header.fold(.shelf, by: 400)
        #expect(header.folded == [.shelf: HonbakoHomeHeader.titleHeight])
        withObservationTracking { _ = header.folded } onChange: { heard.value = true }
        header.fold(.shelf, by: 900)
        header.fold(.source("a"), by: -30)
        #expect(!heard.value, "Pulled down, it stays where it is")
        header.fold(.shelf, by: 0)
        #expect(heard.value && header.folded[.shelf] == 0)
    }

    @Test("Let go halfway, the title is there or gone", arguments: [(-20, -20), (0, 0), (10, 0), (30, 48), (48, 48), (300, 300)])
    func settles(near scroll: Int, at rest: Int) {
        #expect(HonbakoTitleSettling.rest(near: CGFloat(scroll), height: 48) == CGFloat(rest))
        #expect(HonbakoTitleSettling.rest(near: CGFloat(scroll), height: 0) == CGFloat(scroll))
    }
}
