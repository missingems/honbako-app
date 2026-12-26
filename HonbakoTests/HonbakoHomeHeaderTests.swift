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
}
