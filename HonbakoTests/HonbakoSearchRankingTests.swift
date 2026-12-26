@testable import Honbako
import HonbakoKit
import Testing

struct HonbakoSearchRankingTests {
    @Test("Matching titles collapse across sources and keep selectable editions")
    func exactDuplicates() {
        let first = book("One-Punch Man", source: "first", authors: ["ONE"])
        let second = book("one punch man", source: "second", authors: ["One"])
        let groups = HonbakoSearchRanking.groups([second, first, first], query: "one punch")
        #expect(groups.count == 1)
        #expect(groups[0].editions.count == 2)
        #expect(Set(groups[0].editions.map(\.sourceKey)) == ["first", "second"])
    }

    @Test("A saved edition wins without source completion order affecting ranking")
    func deterministicBestEdition() {
        let saved = book("Manga", source: "z", saved: true)
        let other = book("Manga", source: "a")
        let third = book("Manga", source: "m")
        let forward = HonbakoSearchRanking.groups([saved, other, third], query: "manga")
        let backward = HonbakoSearchRanking.groups([third, other, saved], query: "manga")
        #expect(forward.map(\.book.id) == backward.map(\.book.id))
        #expect(forward[0].book.id == saved.id)
        #expect(forward[0].editions.map(\.id) == backward[0].editions.map(\.id))
    }

    @Test("Different authors, sequel numbers and editions within one source stay distinct")
    func conservativeMatching() {
        let works = [
            book("A Story", source: "one", authors: ["Author One"]),
            book("A Story", source: "two", authors: ["Author Two"]),
            book("A Story 2", source: "three", authors: ["Author One"]),
            book("A Story", source: "one", key: "deluxe", authors: ["Author One"])
        ]
        #expect(HonbakoSearchRanking.groups(works, query: "a story").count == 4)
    }

    @Test("Exact query match outranks an unrelated saved title")
    func queryFirst() {
        let exact = book("Blue", source: "a")
        let partial = book("Blue Period", source: "b", saved: true)
        #expect(HonbakoSearchRanking.groups([partial, exact], query: "Blue").first?.book.id == exact.id)
    }

    @Test("Known locked-only editions do not displace a readable search result")
    func readableEditionFirst() {
        let locked = HonbakoBook(manga: .init(sourceKey: "shop", key: "locked", title: "Manga",
            chapters: [.init(key: "locked-chapter", locked: true)]))
        let readable = HonbakoBook(manga: .init(sourceKey: "provider", key: "readable", title: "Manga",
            chapters: [.init(key: "readable-chapter")]))
        #expect(HonbakoSearchRanking.groups([locked, readable], query: "manga").first?.book.id == readable.id)
    }

    @Test("Names are compared in lower case, without accents or signs, whatever the script")
    func normalizedNames() {
        #expect(HonbakoSearchRanking.normalized("  One-Punch   MAN! ") == "one punch man")
        #expect(HonbakoSearchRanking.normalized("Pokémon: Édition №1") == "pokemon edition 1")
        #expect(HonbakoSearchRanking.normalized("サンプル・新装版") == "サンプル 新装版")
        #expect(HonbakoSearchRanking.normalized("呪術廻戦　0") == "呪術廻戦 0")
        #expect(HonbakoSearchRanking.normalized("...").isEmpty)
        #expect(HonbakoSearchRanking.normalized("").isEmpty)
    }

    @Test("An edition joins the first group it fits, past those of its own source")
    func joinsFirstFittingGroup() {
        let groups = HonbakoSearchRanking.groups([
            book("Tide", source: "a", key: "1"), book("Tide", source: "a", key: "2"),
            book("Tide", source: "b", key: "1"), book("Tide", source: "b", key: "2"), book("Tide", source: "c", key: "1")
        ], query: "tide")
        #expect(groups.map { $0.editions.map { $0.sourceKey + $0.manga.key } } == [["a1", "b1", "c1"], ["a2", "b2"]])
    }

    @Test("The words themselves come first, then titles that begin with them, then those that hold them")
    func matchOrder() {
        let books = [book("Tides", source: "a", key: "1"), book("The Moon", source: "a", key: "2"),
                     book("Moonlight", source: "a", key: "3"), book("Moon", source: "a", key: "4")]
        #expect(HonbakoSearchRanking.groups(books, query: "moon").map(\.book.title) == ["Moon", "Moonlight", "The Moon", "Tides"])
    }

    private func book(_ title: String, source: String, key: String = "title", authors: [String]? = nil,
                      saved: Bool = false) -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: source, key: key, title: title, authors: authors), isInLibrary: saved)
    }
}
