@testable import Honbako
import HonbakoKit
import Testing

struct HonbakoReadingModeTests {
    @Test("A book's direction beats the library default, and Automatic follows the library default, then the source")
    func choicesResolve() {
        #expect(ReadingMode.resolve(series: "ltr", default: "rtl", source: .rtl) == .ltr)
        #expect(ReadingMode.resolve(series: "rtl", default: "ltr", source: .ltr) == .rtl)
        #expect(ReadingMode.resolve(series: "auto", default: "ltr", source: .rtl) == .ltr)
        #expect(ReadingMode.resolve(series: "auto", default: "auto", source: .rtl) == .rtl)
        #expect(ReadingMode.resolve(series: nil, default: "ltr", source: .rtl) == .ltr)
    }

    @Test("Reading Mode offers every mode, and shows an earlier version's choices")
    func modeChoices() {
        #expect(ReadingMode.choices.map(\.name) == ["default", "rtl", "ltr", "webtoon", "continuous"])
        #expect([nil, "auto", "default", "vertical", "scroll", "ltr"].map(ReadingMode.choice(saved:))
            == ["default", "default", "default", "continuous", "webtoon", "ltr"])
    }

    @Test("A series' own choice holds whatever its source says; the usual direction doesn't change its reader")
    func ownChoiceHolds() {
        for source in [ReadingMode.rtl, .ltr, .webtoon, .continuous] {
            for (choice, mode) in [("rtl", ReadingMode.rtl), ("ltr", .ltr), ("webtoon", .webtoon), ("continuous", .continuous)] {
                #expect(ReadingMode.resolve(series: choice, default: "rtl", source: source) == mode, "\(choice) of a \(source) source")
            }
        }
        #expect(ReadingMode.resolve(series: nil, default: "rtl", source: .webtoon) == .webtoon)
        #expect(ReadingMode.resolve(series: nil, default: "webtoon", source: .ltr) == .ltr)
    }
}
