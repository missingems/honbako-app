@testable import Honbako
import HonbakoKit
import Testing

struct HonbakoSearchSourceSectionTests {
    @Test("Source sections retain each edition and its provenance, including matching titles")
    func sourceProvenance() {
        let first = HonbakoBook(manga: .init(sourceKey: "first", key: "shared", title: "Shared Manga"))
        let second = HonbakoBook(manga: .init(sourceKey: "second", key: "shared", title: "Shared Manga"))
        let other = HonbakoBook(manga: .init(sourceKey: "first", key: "other", title: "Another Manga"))
        let sections = HonbakoSearchSourceSection.grouping([first, second, other]) { "Catalog \($0)" }
        #expect(sections.map(\.id) == ["first", "second"])
        #expect(sections.map(\.name) == ["Catalog first", "Catalog second"])
        #expect(sections[0].books.map(\.id) == [first.id, other.id])
        #expect(sections[1].books.map(\.id) == [second.id])
        #expect(sections[1].books[0].title == sections[0].books[0].title)
    }

    @Test("A newly ready source appends without displacing the first visible source")
    func stableSourceOrder() {
        let fast = HonbakoBook(manga: .init(sourceKey: "z-fast", key: "one", title: "Ready Manga"))
        let slow = HonbakoBook(manga: .init(sourceKey: "a-slow", key: "two", title: "Late Manga"))
        let before = HonbakoSearchSourceSection.grouping([fast]) { $0 }
        let after = HonbakoSearchSourceSection.grouping([fast, slow]) { $0 }
        #expect(before.first?.id == after.first?.id)
        #expect(after.map(\.id) == ["z-fast", "a-slow"])
        #expect(HonbakoSearchSourceSection.grouping([]) { $0 }.isEmpty)
    }
}
