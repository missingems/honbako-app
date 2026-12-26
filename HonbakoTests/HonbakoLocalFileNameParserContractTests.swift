@testable import Honbako
import Foundation
import Testing

@Suite struct HonbakoLocalFileNameParserContractTests {
    enum Field: Sendable { case series, volume, chapter }

    struct Row: Sendable, CustomTestStringConvertible {
        let filename: String
        let series: String
        let volume: String
        let chapter: String
        let volumeNumber: Float?
        let chapterNumber: Float?
        let quirks: Set<Field>

        init(_ filename: String, series: String, volume: String, chapter: String, volumeNumber: Float?, chapterNumber: Float?,
             quirks: Set<Field> = []) {
            self.filename = filename
            self.series = series
            self.volume = volume
            self.chapter = chapter
            self.volumeNumber = volumeNumber
            self.chapterNumber = chapterNumber
            self.quirks = quirks
        }

        var testDescription: String { filename }
    }

    static let rows: [Row] = [
        .init("Blue Harbor v01 c003.cbz", series: "Blue Harbor", volume: "1", chapter: "3", volumeNumber: 1.0, chapterNumber: 3.0),
        .init("Blue Harbor Vol.2 Ch.10.5.cbz", series: "Blue Harbor", volume: "2", chapter: "10.5", volumeNumber: 2.0, chapterNumber: 10.5),
        .init("Lanterns Vol. 30 Ch. 187.5 - Vol.30 Omake.cbz", series: "Lanterns", volume: "30", chapter: "187.5", volumeNumber: 30.0, chapterNumber: 187.5),
        .init("Natsu_no_Owari_no_Hanashi_v04_ch34_[GROUP].zip", series: "Natsu no Owari no Hanashi", volume: "4", chapter: "34", volumeNumber: 4.0, chapterNumber: 34.0),
        .init("WayFarer-v01-c01.zip", series: "WayFarer", volume: "1", chapter: "1", volumeNumber: 1.0, chapterNumber: 1.0),
        .init("Hoshizora no Tegami - c001-008 (v01) [Some Group].cbz", series: "Hoshizora no Tegami", volume: "1", chapter: "1-8", volumeNumber: 1.0, chapterNumber: 1.0),
        .init("White Kettle - v4 c17 [scans].cbz", series: "White Kettle", volume: "4", chapter: "17", volumeNumber: 4.0, chapterNumber: 17.0),
        .init("Old Towns Slowest Baker Hiroshi_v11_c90-98.zip", series: "Old Towns Slowest Baker Hiroshi", volume: "11", chapter: "90-98", volumeNumber: 11.0, chapterNumber: 90.0),
        .init("Walk in the Paper Garden v16-17.cbz", series: "Walk in the Paper Garden", volume: "16-17", chapter: "", volumeNumber: 16.0, chapterNumber: nil),
        .init("Totemo Shizuka [Volume 11].cbz", series: "Totemo Shizuka", volume: "11", chapter: "", volumeNumber: 11.0, chapterNumber: nil),
        .init("Walking in the GarDENN - Volume 01.cbz", series: "Walking in the GarDENN", volume: "1", chapter: "", volumeNumber: 1.0, chapterNumber: nil),
        .init("Machi no Ohanashi vol. 10.cbz", series: "Machi no Ohanashi", volume: "10", chapter: "", volumeNumber: 10.0, chapterNumber: nil),
        .init("Hana The Bread Baker - Chapter 027 Quiet Morning.cbz", series: "Hana The Bread Baker", volume: "", chapter: "27", volumeNumber: nil, chapterNumber: 27.0),
        .init("Please Come In, Yamada-San! - Chapter 038.5 - Volume Announcement.cbz", series: "Please Come In, Yamada-San!", volume: "", chapter: "38.5", volumeNumber: nil, chapterNumber: 38.5),
        .init("Hikari ga SHINE! 018 (2019) (Digital) (GrOuP).cbz", series: "Hikari ga SHINE!", volume: "", chapter: "18", volumeNumber: nil, chapterNumber: 18.0),
        .init("Hikari ga SHINE! 018.5 (2019) (Digital) (GrOuP).cbz", series: "Hikari ga SHINE!", volume: "", chapter: "18.5", volumeNumber: nil, chapterNumber: 18.5),
        .init("Kettle Keeper - Brand New Day 006.5 (2019) (Digital) (some-Group).cbz", series: "Kettle Keeper - Brand New Day", volume: "", chapter: "6.5", volumeNumber: nil, chapterNumber: 6.5),
        .init("Lighthouse_01_[Noodles].zip", series: "Lighthouse", volume: "", chapter: "1", volumeNumber: nil, chapterNumber: 1.0),
        .init("Lighthouse_153b_RHS.zip", series: "Lighthouse", volume: "", chapter: "153.5", volumeNumber: nil, chapterNumber: 153.5),
        .init("Yoru-Machi_SomeGroup_Chapter21.zip", series: "Yoru-Machi SomeGroup", volume: "", chapter: "21", volumeNumber: nil, chapterNumber: 21.0),
        .init("[Group]_Amayadori_MS_vol01_chp02.rar", series: "Amayadori MS", volume: "1", chapter: "2", volumeNumber: 1.0, chapterNumber: 2.0),
        .init("Tower Of God S01 014 (CBT) (digital).cbz", series: "Tower Of God", volume: "1", chapter: "14", volumeNumber: 1.0, chapterNumber: 14.0),
        .init("Noblesse - Episode 429 (74 Pages).cbz", series: "Noblesse", volume: "", chapter: "429", volumeNumber: nil, chapterNumber: 429.0),
        .init("Tsukimiya ch01-05.zip", series: "Tsukimiya", volume: "", chapter: "1-5", volumeNumber: nil, chapterNumber: 1.0),
        .init("Magi - Ch.252-005.cbz", series: "Magi", volume: "", chapter: "252-5", volumeNumber: nil, chapterNumber: 252.0),
        .init("Bleach 001-002.cbz", series: "Bleach", volume: "", chapter: "1-2", volumeNumber: nil, chapterNumber: 1.0),
        .init("Akiiro Bousou Biyori - 01.cbz", series: "Akiiro Bousou Biyori", volume: "", chapter: "1", volumeNumber: nil, chapterNumber: 1.0),
        .init("Kedouin Makoto - Corpse Party Musume, Chapter 19 [Dametrans].zip", series: "Kedouin Makoto - Corpse Party Musume", volume: "", chapter: "19", volumeNumber: nil, chapterNumber: 19.0),
        .init("Kyochuu Rettou T3.cbz", series: "Kyochuu Rettou", volume: "3", chapter: "", volumeNumber: 3.0, chapterNumber: nil),
        .init("Kyochuu Rettou - Tome 3.cbz", series: "Kyochuu Rettou", volume: "3", chapter: "3", volumeNumber: 3.0, chapterNumber: 3.0, quirks: [.chapter]),
        .init("Grand Blue Dreaming - SP02 Extra (2019) (Digital) (some-Group).cbz", series: "Grand Blue Dreaming", volume: "", chapter: "", volumeNumber: nil, chapterNumber: nil, quirks: [.chapter]),
        .init("Akame ga KILL! ZERO (2016-2019) (Digital) (GrOuP).cbz", series: "Akame ga KILL! ZERO", volume: "", chapter: "", volumeNumber: nil, chapterNumber: nil),
        .init("Clockwork Gardener chapters 101-108.cbz", series: "Clockwork Gardener", volume: "", chapter: "101-108", volumeNumber: nil, chapterNumber: 101.0),
        .init("Series Name c000.cbz", series: "Series Name", volume: "", chapter: "0", volumeNumber: nil, chapterNumber: 0.0),
        .init("サンプル 第3巻.cbz", series: "サンプル", volume: "3", chapter: "", volumeNumber: 3.0, chapterNumber: nil),
        .init("夕暮れの町 12巻.zip", series: "夕暮れの町", volume: "12", chapter: "", volumeNumber: 12.0, chapterNumber: nil),
        .init("ソラとヒカリ 第1話.cbz", series: "", volume: "", chapter: "1", volumeNumber: nil, chapterNumber: 1.0, quirks: [.series]),
        .init("山间小镇完全版 第03卷 天下.cbz", series: "", volume: "3", chapter: "", volumeNumber: 3.0, chapterNumber: nil, quirks: [.series]),
        .init("小店online 第1册.cbz", series: "", volume: "1", chapter: "", volumeNumber: 1.0, chapterNumber: nil, quirks: [.series]),
        .init("迷你花园漫画第25话.cbz", series: "", volume: "", chapter: "25", volumeNumber: nil, chapterNumber: 25.0, quirks: [.series]),
        .init("봄날의 집! 2년 후 1권.cbz", series: "봄날의 집! 2년 후", volume: "1", chapter: "", volumeNumber: 1.0, chapterNumber: nil),
        .init("Фонарь Том 2.cbz", series: "Фонарь", volume: "2", chapter: "2", volumeNumber: 2.0, chapterNumber: 2.0, quirks: [.chapter]),
        .init("Фонарь Глава 15.cbz", series: "Фонарь", volume: "", chapter: "15", volumeNumber: nil, chapterNumber: 15.0),
        .init("My Series.cbz", series: "", volume: "", chapter: "", volumeNumber: nil, chapterNumber: nil, quirks: [.series]),
        .init("Volume 3.cbz", series: "", volume: "3", chapter: "", volumeNumber: 3.0, chapterNumber: nil),
        .init("chapter_1.0.cbz", series: "", volume: "", chapter: "", volumeNumber: nil, chapterNumber: nil, quirks: [.series, .chapter]),
        .init("volume_2.0_chapter_10.5.cbz", series: "", volume: "", chapter: "10", volumeNumber: nil, chapterNumber: 10.0, quirks: [.volume, .chapter]),
        .init("Series v1.5.cbz", series: "Series", volume: "1.5", chapter: "", volumeNumber: 1.5, chapterNumber: nil),
        .init("Series Vol 1-3.cbz", series: "Series", volume: "1", chapter: "", volumeNumber: 1.0, chapterNumber: nil, quirks: [.volume]),
        .init("Series c01-c02.cbz", series: "Series", volume: "", chapter: "1-2", volumeNumber: nil, chapterNumber: 1.0),
        .init("Blue Harbor - Vol 4 ch 2 - vol 6 omakes.cbz", series: "Blue Harbor", volume: "4", chapter: "2", volumeNumber: 4.0, chapterNumber: 2.0),
        .init("Kaze no Shima - Vol. 30 Ch. 187.5 - Vol.31 Omake.cbz", series: "Kaze no Shima", volume: "30", chapter: "187.5", volumeNumber: 30.0, chapterNumber: 187.5),
        .init("Morning Notes Vol. 0001 Ch. 0001 - Some Scans (gb).cbz", series: "Morning Notes", volume: "1", chapter: "1", volumeNumber: 1.0, chapterNumber: 1.0),
        .init("Kamome no Kaeru Koro ni - Episode 3 - Supper of the Silver Baker #02.cbz", series: "Kamome no Kaeru Koro ni", volume: "", chapter: "2", volumeNumber: nil, chapterNumber: 2.0),
        .init("Omnibus Edition Series v01.cbz", series: "Series", volume: "1", chapter: "", volumeNumber: 1.0, chapterNumber: nil),
        .init("001.cbz", series: "", volume: "", chapter: "", volumeNumber: nil, chapterNumber: nil, quirks: [.chapter]),
    ]

    @Test("Series, volume and chapter for realistic file names", arguments: rows)
    func parses(row: Row) {
        check(.series, row) {
            #expect(BookName(row.filename).series == row.series)
        }
        check(.volume, row) {
            #expect((BookName(row.filename).volume?.text ?? "") == row.volume)
            #expect(BookName(row.filename).volume?.first == row.volumeNumber)
        }
        check(.chapter, row) {
            #expect((BookName(row.filename).chapter?.text ?? "") == row.chapter)
            #expect(BookName(row.filename).chapter?.first == row.chapterNumber)
        }
    }

    private func check(_ field: Field, _ row: Row, _ body: () -> Void) {
        if row.quirks.contains(field) {
            withKnownIssue("Current behaviour that looks accidental; not normative", isIntermittent: true) { body() }
        } else {
            body()
        }
    }

    @Test("Quirk rows are a small minority")
    func quirkCount() {
        #expect(Self.rows.filter { !$0.quirks.isEmpty }.count == 12)
    }

    @Test("The table is broad enough")
    func tableSize() {
        #expect(Self.rows.count >= 50)
        #expect(Self.rows.filter(\.quirks.isEmpty).count >= 40)
    }

    @Test("Numbers lose leading zeros, ranges keep both ends, and the numeric value is the start of a range")
    func numberRules() {
        #expect((BookName("Series c000.cbz").chapter?.text ?? "") == "0")
        #expect((BookName("Series c007.cbz").chapter?.text ?? "") == "7")
        #expect((BookName("Series c01-c02.cbz").chapter?.text ?? "") == "1-2")
        #expect(BookName("Series c01-c02.cbz").chapter?.first == 1)
        #expect((BookName("Walk in the Paper Garden v16-17.cbz").volume?.text ?? "") == "16-17")
        #expect(BookName("Walk in the Paper Garden v16-17.cbz").volume?.first == 16)
        #expect((BookName("Lighthouse_153b_RHS.zip").chapter?.text ?? "") == "153.5")
    }

    @Test("The extension does not matter and names without numbers give empty strings and nil numbers")
    func emptyResults() {
        for name in ["", "cover.jpg", "README", "My Series.cbz"] {
            #expect((BookName(name).volume?.text ?? "") == "")
            #expect((BookName(name).chapter?.text ?? "") == "")
            #expect(BookName(name).volume?.first == nil)
            #expect(BookName(name).chapter?.first == nil)
        }
        #expect(BookName("").series == "")
        #expect((BookName("Blue Harbor v01 c003.zip").volume?.text ?? "") == "1")
        #expect((BookName("Blue Harbor v01 c003").volume?.text ?? "") == "1")
        #expect((BookName("Blue Harbor v01 c003").chapter?.text ?? "") == "3")
    }

    @Test("Matching is case-insensitive")
    func caseInsensitive() {
        #expect((BookName("BLUE HARBOR V01 C003.CBZ").volume?.text ?? "") == "1")
        #expect((BookName("BLUE HARBOR V01 C003.CBZ").chapter?.text ?? "") == "3")
        #expect(BookName("BLUE HARBOR V01 C003.CBZ").series == "BLUE HARBOR")
    }
}
