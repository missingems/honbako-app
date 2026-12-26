@testable import Honbako
import CoreGraphics
import Foundation
import Testing

@Suite struct HonbakoPanelDetectionEvalTests {
    @Test func scoresWellOnSyntheticPages() {
        var score = PanelDetectionScore()
        var misses: [String] = []
        var times: [Double] = []
        for page in SyntheticPanelPages.all() {
            let start = DispatchTime.now().uptimeNanoseconds
            let found = HonbakoPanelDetector.detect(in: page.image, rightToLeft: page.rightToLeft)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            let result = PanelDetectionScore.judge(found: found, page: page)
            score.add(result)
            if !result.exact { misses.append("\(page.name): found \(found.count), want \(page.expected.count)") }
            if page.family == "splash" { #expect(found.isEmpty, "\(page.name)") }
            if ["owner-diagonal-a", "owner-staggered-a", "owner-sfx-stack-a", "owner-floorboards-a"].contains(page.name) {
                #expect(result.exact, "\(page.name): \(found)")
            }
        }
        #expect(score.exactRate >= 0.9, "exact \(score.exactPages)/\(score.pages); misses: \(misses)")
        #expect(score.f1 >= 0.95, "F1 \(score.f1); misses: \(misses)")
        #expect(score.orderRate >= 0.95, "order \(score.orderedPages)/\(score.orderJudgedPages)")

        times.sort()
        let median = times[times.count / 2], worst = times.last ?? 0
        print("Panel detection over \(times.count) synthetic pages: median \(String(format: "%.1f", median)) ms, max \(String(format: "%.1f", worst)) ms")
        #if !DEBUG
        #expect(median < 50, "median \(median) ms")
        #endif
    }

    @Test func speedLinesAreNotGutters() {
        for variation in UInt64(1)...2 {
            for page in SyntheticPanelPages.all(variation: variation) where page.name.contains("speedlines") {
                let found = HonbakoPanelDetector.detect(in: page.image, rightToLeft: page.rightToLeft)
                #expect(PanelDetectionScore.judge(found: found, page: page).exact,
                        "\(page.name) seed \(variation): found \(found.count), want \(page.expected.count)")
            }
        }
    }
}
