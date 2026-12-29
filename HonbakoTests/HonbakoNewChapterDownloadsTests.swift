@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@Suite("New chapters saved by themselves: which ones")
struct HonbakoNewChapterPlanTests {
    private typealias Record = NewChapterDownloads.Record
    private typealias Stored = NewChapterDownloads.Stored

    private func chapters(_ numbers: ClosedRange<Int>) -> [HonbakoKit.Chapter] {
        numbers.map { .init(key: "\($0)", chapterNumber: Float($0)) }
    }

    private func stored(_ chapters: [HonbakoKit.Chapter], finished: Set<String> = [], team: Set<String> = []) -> Stored {
        .init(chapters: chapters, shown: Set(chapters.map(\.key)), finished: finished, team: team)
    }

    private func plan(_ record: Record, _ stored: Stored, listed: [String: OfflineState] = [:], here: Set<String> = [], most: Int = 3) -> NewChapterPlan {
        NewChapterPlan(record, stored: stored, listed: listed, most: most) { here.contains($0) }
    }

    @Test("What was there when it was turned on is left alone, and so is the first list of a book that had none")
    func onlyNew() {
        let before = Record(known: ["1", "2"])
        #expect(plan(before, stored(chapters(1...2))).fetched.isEmpty)
        #expect(plan(before, stored(chapters(1...4))).fetched.map(\.key) == ["3", "4"])
        let first = plan(Record(), stored(chapters(1...4)))
        #expect(first.fetched.isEmpty && first.record.known == ["1", "2", "3", "4"])
        #expect(plan(Record(), stored([])).record.known == nil)
        #expect(plan(before, stored([])).record == before, "A list that came back empty says nothing")
    }

    @Test("A site that names every chapter anew doesn't have the whole book saved")
    func renamed() {
        let renamed = (1...40).map { HonbakoKit.Chapter(key: "new-\($0)", chapterNumber: Float($0)) }
        let plan = plan(Record(known: ["1", "2"]), stored(renamed))
        #expect(plan.fetched.isEmpty && plan.record.known?.count == 40)
    }

    @Test("Only so many are saved, the next ones to read first, and an unread one is never cleared for a newer")
    func room() {
        let first = plan(Record(known: ["1"]), stored(chapters(1...9)))
        #expect(first.fetched.map(\.key) == ["2", "3", "4"] && first.record.saved == ["2", "3", "4"])
        let full = plan(first.record, stored(chapters(1...9)), here: ["2", "3", "4"])
        #expect(full.fetched.isEmpty && full.cleared.isEmpty && full.record == first.record)
        let read = plan(first.record, stored(chapters(1...9), finished: ["2", "3"]), here: ["2", "3", "4"])
        #expect(read.cleared == ["2", "3"] && read.fetched.map(\.key) == ["5", "6"])
        #expect(read.record.saved == ["4", "5", "6"] && read.record.known == ["1", "2", "3"])
        let spare = plan(Record(known: ["1"], saved: ["2"]), stored(chapters(1...3), finished: ["2"]), here: ["2"])
        #expect(spare.cleared.isEmpty && spare.fetched.map(\.key) == ["3"])
        #expect(plan(first.record, stored(chapters(1...9)), listed: ["2": .waiting, "3": .held, "4": .saving(page: 1, of: 2)]).fetched.isEmpty)
    }

    @Test("What the reader read, threw away, stopped or saved is theirs; what failed is tried again")
    func readers() {
        let before = Record(known: ["1"], saved: ["2", "3"])
        let gone = plan(before, stored(chapters(1...3)), here: ["3"])
        #expect(gone.fetched.isEmpty && gone.record == Record(known: ["1", "2"], saved: ["3"]))
        let failed = plan(before, stored(chapters(1...3)), listed: ["2": .failed], here: ["3"])
        #expect(failed.fetched.map(\.key) == ["2"] && failed.record == before)
        let own = plan(Record(known: ["1"]), stored(chapters(1...4), finished: ["3"]), listed: ["4": .waiting], here: ["2"])
        #expect(own.fetched.isEmpty && own.record == Record(known: ["1", "2", "3"]))
    }

    @Test("One read elsewhere before its turn came isn't saved any more, and makes room")
    func readWhileWaiting() {
        let before = Record(known: ["1"], saved: ["2", "3", "4"])
        let plan = plan(before, stored(chapters(1...6), finished: ["2", "3"]), listed: ["2": .held, "3": .failed, "4": .waiting])
        #expect(plan.stopped == ["2", "3"] && plan.fetched.map(\.key) == ["5", "6"] && plan.cleared.isEmpty)
        #expect(plan.record == Record(known: ["1", "2", "3"], saved: ["4", "5", "6"]))
    }

    @Test("Locked chapters and those the reader doesn't want to see wait until that changes")
    func hidden() {
        var book = stored(chapters(1...2) + [.init(key: "3", chapterNumber: 3, locked: true)])
        book.shown = ["1", "3"]
        let plan = plan(Record(known: ["1"]), book)
        #expect(plan.fetched.isEmpty && plan.record.known == ["1"])
    }

    @Test("Of one chapter put up by several teams one is saved, by the team read last if it is there")
    func copies() {
        let new: [HonbakoKit.Chapter] = [
            .init(key: "1b", chapterNumber: 1, scanlators: ["B"]),
            .init(key: "2a", chapterNumber: 2, scanlators: ["A"]), .init(key: "2b", chapterNumber: 2, scanlators: ["B"]),
            .init(key: "3a", chapterNumber: 3, scanlators: ["A"]), .init(key: "3c", chapterNumber: 3, scanlators: ["C"])
        ]
        let all = [HonbakoKit.Chapter(key: "1a", chapterNumber: 1, scanlators: ["A"])] + new
        let plan = plan(Record(known: ["1a"]), stored(all, team: ["B"]))
        #expect(plan.fetched.map(\.key) == ["2b", "3a"])
        #expect(plan.record.known == ["1a", "1b", "2a", "3c"])
        let later = self.plan(Record(known: ["1a", "1b"], saved: ["2a"]), stored(Array(all.prefix(4))), here: ["2a"])
        #expect(later.fetched.isEmpty && later.record.known == ["1a", "1b", "2b"])
    }
}
