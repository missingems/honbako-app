@testable import Honbako
import Foundation
import HonbakoKit
import Testing

struct HonbakoLibraryRefreshTaskTests {
    @Test("Of the work and the end of its time, only the first to come answers iOS")
    func once() async {
        let end = Once()
        let answers = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<50 { group.addTask { end.isFirst() } }
            return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        #expect(answers == 1)
        #expect(!end.isFirst())
    }

    @Test("The saved choices of how often to look mean what they did", arguments: [
        ("12hours", 43_200), ("daily", 86_400), ("2days", 172_800), ("weekly", 604_800), ("never", nil), ("unknown", nil)
    ] as [(String, TimeInterval?)])
    func intervals(choice: String, seconds: TimeInterval?) {
        #expect(ChapterWatch.interval(of: choice) == seconds)
    }

    @Test("The order saved with a book is read as before, whatever stood in the bits above it", arguments: [
        (0, ChapterOrder.Way.source, false), (1, .source, true), (2, .number, false), (3, .number, true), (4, .date, false), (5, .date, true),
        (0b1000_0011, .number, true), (0b110, .source, false)
    ])
    func order(saved: Int, way: ChapterOrder.Way, isAscending: Bool) {
        #expect(ChapterOrder(saved: Int16(saved)) == ChapterOrder(way, isAscending: isAscending))
        if saved < 6 { #expect(ChapterOrder(way, isAscending: isAscending).saved == saved) }
    }
}

struct HonbakoNextChapterTests {
    private let chapters = ["1", "2", "3", "4"].map { HonbakoKit.Chapter(key: $0, locked: $0 == "3") }
    private func place(_ day: Double, _ isFinished: Bool = false) -> ReadingPlace { .init(page: 3, isFinished: isFinished, at: Date(timeIntervalSince1970: day)) }
    private func next(_ places: [String: ReadingPlace], reopens: Bool = false) -> String? {
        ChaptersToRead.next(in: chapters, places: places, reopens: reopens)?.key
    }

    @Test("A book opens at the chapter read last, or at the first left to read")
    func next() {
        #expect(next([:]) == "1")
        #expect(next(["2": place(100), "4": place(50)]) == "2")
        #expect(next(["1": place(100, true), "2": place(90)]) == "2", "One that is finished isn't gone back to")
        #expect(next(["1": place(100, true)]) == "2")
        #expect(next(["1": place(1, true), "2": place(2, true)]) == "4", "One that can't be opened is passed over")
        #expect(next(["1": place(1, true), "2": place(1, true), "3": place(1), "4": place(1, true)]) == nil)
    }

    @Test("When finished chapters are opened again, the furthest of those marked together is")
    func reopens() {
        #expect(next(["1": place(5, true), "2": place(5, true), "4": place(1)], reopens: true) == "2")
        #expect(next(["1": place(5, true), "4": place(9)], reopens: true) == "4")
    }

    @Test("A bookmark that nothing was read in says nothing")
    func untouched() {
        #expect(next(["2": .init(page: -1, isFinished: false, at: .distantPast)]) == "1")
        #expect(next(["2": .init(page: -1, isFinished: false, at: nil)]) == "1")
    }
}
