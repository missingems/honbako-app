@testable import Honbako
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoSpreadStabilityTests {
    @Test("A page found wide beside the spread on screen re-pairs only the spreads not yet shown")
    func wideFoundLaterKeepsTheVisibleSpread() throws {
        let before = ReaderPagedGraph.pairs(count: 20, wide: [11], spreads: [], offset: true)
        #expect(before.contains([10]))
        let fresh = ReaderPagedGraph.pairs(count: 20, wide: [8, 11], spreads: [], offset: true)
        #expect(!fresh.contains([10]) && fresh.contains([9, 10]))
        let kept = try #require(ReaderPagedGraph.pairs(count: 20, wide: [8, 11], spreads: [], offset: true, keeping: [10]))
        #expect(kept.contains([10]), "The spread on screen stays as it is")
        #expect(kept.contains([8]) && kept.contains([11]), "Wide pages still stand alone across both pages")
        #expect(kept.flatMap { $0 } == Array(1...20), "Every page is still shown once, in order")
        #expect(kept.filter { $0[0] > 10 } == fresh.filter { $0[0] > 10 }, "Past the spread on screen the pairing is as before")
    }

    @Test("A pair on screen stays paired when a page found wide further back changes the parity")
    func pairOnScreenKeepsItsPartner() throws {
        let kept = try #require(ReaderPagedGraph.pairs(count: 12, wide: [3], spreads: [], offset: false, keeping: [6, 7]))
        #expect(kept.contains([6, 7]))
        #expect(kept.contains([3]))
        #expect(kept.flatMap { $0 } == Array(1...12))
        #expect(kept.allSatisfy { $0.count <= 2 })
    }

    @Test("A page on screen that turns out wide is shown across both pages, not kept squeezed")
    func wideOnScreenIsNotKept() {
        #expect(ReaderPagedGraph.pairs(count: 12, wide: [8], spreads: [], offset: false, keeping: [8, 9]) == nil)
        #expect(ReaderPagedGraph.pairs(count: 12, wide: [8], spreads: [], offset: false, keeping: [8]) == nil)
    }

    @Test("Crossing a chapter's seam again and again leaves one light on the binding, as dark as the first time")
    func seamCrossingsKeepOneBindingLight() {
        let shared = UIViewController()
        let own = ReaderBookSpreadViewController(leaves: [UIViewController(), shared])
        let preview = ReaderBookSpreadViewController(leaves: [shared, UIViewController()])
        func show(_ spread: ReaderBookSpreadViewController) {
            spread.attachLeaves()
            spread.view.frame = CGRect(x: 0, y: 0, width: 900, height: 650)
            spread.view.setNeedsLayout()
            spread.view.layoutIfNeeded()
        }
        func lights() -> [CALayer] {
            shared.view.layer.sublayers?.filter { $0.name == ReaderBookSpineView.bindingLightingName } ?? []
        }
        show(own)
        let first = lights().map(\.opacity)
        #expect(first.count == 1)
        for crossing in 1...8 {
            show(crossing.isMultiple(of: 2) ? own : preview)
            #expect(lights().count == 1, "Crossing \(crossing) stacks no second light")
            #expect(lights().map(\.opacity) == first)
        }
    }
}
