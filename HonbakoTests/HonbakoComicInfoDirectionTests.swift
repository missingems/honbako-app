@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@Suite("ComicInfo reading direction")
struct HonbakoComicInfoDirectionTests {
    private func viewer(for manga: String?) throws -> Viewer {
        let field = manga.map { "<Manga>\($0)</Manga>" } ?? ""
        let xml = "<?xml version=\"1.0\"?><ComicInfo><Series>S</Series>\(field)</ComicInfo>"
        let info = try #require(ComicInfo(xml: Data(xml.utf8)))
        return info.filling(HonbakoKit.Manga(sourceKey: "local", key: "s", title: "")).viewer
    }

    @Test("YesAndRightToLeft reads right to left")
    func rightToLeft() throws {
        #expect(try viewer(for: "YesAndRightToLeft") == .rightToLeft)
    }

    @Test("No (a Western comic) reads left to right")
    func notManga() throws {
        #expect(try viewer(for: "No") == .leftToRight)
    }

    @Test("Yes or a missing field keeps the series' own setting")
    func unspecified() throws {
        let original = HonbakoKit.Manga(sourceKey: "local", key: "s", title: "").viewer
        #expect(try viewer(for: "Yes") == original)
        #expect(try viewer(for: nil) == original)
    }

    @Test("The written file keeps its elements, their order and the escaping, leaves out empty ones, and reads back the same")
    func writtenFile() throws {
        let info = ComicInfo(
            title: "A & B <\"'>", series: "S", number: "1.5", count: 3, volume: 2, summary: "", notes: "n", year: 2024, month: 5, day: 6,
            writer: "W", penciller: "P", translator: "T", genre: "G", tags: "x, y", web: "https://example.test/a", languageIso: "en",
            manga: .yesAndRightToLeft, ageRating: .ma15
        )
        let xml = info.xml
        #expect(xml == """
        <?xml version="1.0" encoding="UTF-8"?>
        <ComicInfo>
          <Title>A &amp; B &lt;&quot;&apos;&gt;</Title>
          <Series>S</Series>
          <Number>1.5</Number>
          <Count>3</Count>
          <Volume>2</Volume>
          <Notes>n</Notes>
          <Year>2024</Year>
          <Month>5</Month>
          <Day>6</Day>
          <Writer>W</Writer>
          <Penciller>P</Penciller>
          <Translator>T</Translator>
          <Genre>G</Genre>
          <Tags>x, y</Tags>
          <Web>https://example.test/a</Web>
          <LanguageISO>en</LanguageISO>
          <Manga>YesAndRightToLeft</Manga>
          <AgeRating>MA15+</AgeRating>
        </ComicInfo>
        """)
        var expected = info
        expected.summary = nil
        #expect(ComicInfo(xml: Data(xml.utf8)) == expected)
        #expect(ComicInfo(xml: Data("not xml".utf8)) == nil)
        #expect(ComicInfo(xml: Data("<ComicInfo><Volume>two</Volume><Other>x</Other></ComicInfo>".utf8)) == ComicInfo())
    }

    @Test("A kept chapter says which one it is, also when an earlier version saved it", arguments: ["!HONBAKODATA", "!AIDOKUDATA"])
    func identity(mark: String) throws {
        let notes = mark + #"{"sourceKey":"java:en.site","mangaKey":"/series/a","chapterKey":"/c/1"}"#
        let info = try #require(ComicInfo(xml: Data(ComicInfo(title: "One", series: "A Story", number: "1", notes: notes).xml.utf8)))
        #expect(info.book?.identifier == MangaIdentifier(sourceKey: "java:en.site", mangaKey: "/series/a"))
        #expect(info.book?.title == "A Story")
        #expect(info.chapter?.key == "/c/1" && info.chapter?.chapterNumber == 1)
        let written = ComicInfo(.init(sourceKey: "s", key: "b", title: "B"), .init(key: "c"))
        #expect(written.notes?.hasPrefix("!HONBAKODATA") == true && written.chapter?.key == "c")
        #expect(ComicInfo(notes: "just a note").book == nil)
    }
}
