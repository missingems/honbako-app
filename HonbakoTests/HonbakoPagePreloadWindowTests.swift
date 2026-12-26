@testable import Honbako
import Testing

struct HonbakoPagePreloadWindowTests {
    @Test("Two turns behind stay decoded: two pages on a single-page reader, two spreads on a two-page one")
    func keepsTwoTurnsBehind() {
        #expect(HonbakoPagePreloadWindow.range(around: 10, visibleCount: 1, total: 40) == 8...16)
        #expect(HonbakoPagePreloadWindow.range(around: 10, visibleCount: 2, total: 40) == 6...17)
        #expect(HonbakoPagePreloadWindow.range(around: 2, visibleCount: 2, total: 40) == 1...9)
        #expect(HonbakoPagePreloadWindow.range(around: 39, visibleCount: 2, total: 40) == 35...40)
        #expect(HonbakoPagePreloadWindow.range(around: 1, visibleCount: 2, total: 0) == nil)
    }

    @Test("A wide page or a page beside a blank still keeps two spreads behind")
    func turnsAreSpreads() {
        #expect(HonbakoPagePreloadWindow.range(around: 10, visibleCount: 1, turnSize: 2, total: 40) == 6...16)
    }

    @Test("Turning back keeps a third turn behind, and the pages ahead stay")
    func travellingBackKeepsMoreBehind() {
        #expect(HonbakoPagePreloadWindow.range(around: 20, visibleCount: 2, turnSize: 2, travellingBack: true, total: 40) == 14...27)
        #expect(HonbakoPagePreloadWindow.range(around: 20, visibleCount: 1, turnSize: 1, travellingBack: true, total: 40) == 17...26)
    }

    @Test("The next turn's pages are asked for first, in the direction of travel")
    func loadsNearestInTheDirectionOfTravel() {
        let window = 14...27
        #expect(HonbakoPagePreloadWindow.loadingOrder(of: window, firstVisiblePage: 20, visibleCount: 2, travellingBack: true)
            == [20, 21, 19, 18, 17, 16, 15, 14, 22, 23, 24, 25, 26, 27])
        #expect(HonbakoPagePreloadWindow.loadingOrder(of: 6...17, firstVisiblePage: 10, visibleCount: 2, travellingBack: false)
            == [10, 11, 12, 13, 14, 15, 16, 17, 9, 8, 7, 6])
    }

    @Test("An opening book asks for the pages it turns past straight after the next turn's")
    func opensPastTheEarlierPages() {
        #expect(HonbakoPagePreloadWindow.loadingOrder(of: 6...17, firstVisiblePage: 10, visibleCount: 2, travellingBack: false, openingPast: 3)
            == [10, 11, 12, 13, 9, 8, 7, 14, 15, 16, 17, 6])
        #expect(HonbakoPagePreloadWindow.loadingOrder(of: 8...16, firstVisiblePage: 10, visibleCount: 1, travellingBack: false, openingPast: 3)
            == [10, 11, 12, 9, 8, 7, 13, 14, 15, 16])
        #expect(HonbakoPagePreloadWindow.loadingOrder(of: 1...7, firstVisiblePage: 1, visibleCount: 1, travellingBack: false, openingPast: 3)
            == [1, 2, 3, 4, 5, 6, 7])
        #expect(HonbakoPagePreloadWindow.loadingOrder(of: 6...8, firstVisiblePage: 8, visibleCount: 1, travellingBack: false, openingPast: 3)
            == [8, 7, 6, 5])
    }
}
