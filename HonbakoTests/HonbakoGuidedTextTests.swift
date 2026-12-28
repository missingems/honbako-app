@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoGuidedTextTests {
    private static let column = CGSize(width: 340, height: 500)

    private func text(_ markdown: String) -> GuidedText {
        GuidedText.make(markdown, style: TypeStyle(), ink: .black, column: Self.column)
    }

    private func sentences(_ markdown: String) -> [String] {
        let text = text(markdown)
        return text.sentences.map { text.letters.substring(with: $0.range) }
    }

    private func words(_ sentence: String) -> [String] {
        GuidedText.words(in: sentence).map { (sentence as NSString).substring(with: $0) }
    }

    @Test("A text is cut into its headings and sentences, and none runs over the end of a paragraph")
    func cutsSentences() {
        #expect(sentences("# Part 1\n\nThe boat sank. Nobody minded!\n\nIt was only *paper*") ==
            ["Part 1", "The boat sank.", "Nobody minded!", "It was only paper"])
        #expect(sentences("船は紙でできていた。誰も気にしなかった。") == ["船は紙でできていた。", "誰も気にしなかった。"])
        #expect(sentences("家がありました。「どこへ行くの？」と聞きました。「さあ。」誰も知りません。") ==
            ["家がありました。", "「どこへ行くの？」と聞きました。", "「さあ。」", "誰も知りません。"])
        #expect(sentences("“Where to?” she asked. “Home.”") == ["“Where to?” she asked.", "“Home.”"])
        #expect(sentences("").isEmpty && sentences("\n\n  \n").isEmpty)
        #expect(sentences("1. First thing\n2. Second thing") == ["1.\tFirst thing", "2.\tSecond thing"])
    }

    @Test("A sentence too long for a screen is cut at a pause, and nothing of it is lost")
    func cutsLongSentences() {
        let clause = "and the river went on past the mill and the bridge and the last of the lamps, "
        let long = "The boat was small, " + String(repeating: clause, count: 12) + "until it was gone."
        let pieces = sentences(long)
        #expect(pieces.count > 2 && pieces.allSatisfy { $0.count <= 300 })
        #expect(pieces.dropLast().allSatisfy { $0.hasSuffix(",") })
        #expect(pieces.joined(separator: " ") == long)

        let unbroken = String(repeating: "あ", count: 500)
        #expect(sentences(unbroken).joined() == unbroken)
    }

    @Test("Words keep the marks written against them, and a Japanese ending stays with its word")
    func cutsWords() {
        #expect(words("“Stop!” she said — don't go.") == ["“Stop!”", "she", "said", "—", "don't", "go."])
        #expect(words("") == [])
        for sentence in ["私は学校に行きました。", "「船は紙でできていた」と彼は言った。", "他们说：“我们明天去北京。”", "ฉันรักแมว"] {
            let found = words(sentence)
            #expect(found.count > 1, "\(sentence)")
            #expect(found.joined() == sentence, "No sign is lost or read twice")
            #expect(!found.contains { $0.hasPrefix("。") || $0.hasPrefix("」") || $0.hasSuffix("「") }, "\(found)")
        }
        #expect(words("私は学校に行きました。").first == "私は")
    }

    @Test("A long word and the end of a sentence are given more time")
    func timesWords() {
        #expect(GuidedText.weight(of: "boat") == 1)
        #expect(GuidedText.weight(of: "extraordinary") > 1)
        #expect(GuidedText.weight(of: "boat,") > 1 && GuidedText.weight(of: "boat.”") > GuidedText.weight(of: "boat,"))
        let text = text("One two three four.")
        #expect(text.seconds(forSentence: 0, wordsPerMinute: 60) > text.seconds(forSentence: 0, wordsPerMinute: 240))
        #expect(text.seconds(forSentence: 9, wordsPerMinute: 250) > 0)
    }

    @Test("Every sentence is found again from how far down the text it was")
    func findsPlaces() {
        let text = text((1...300).map { "Sentence number \($0) is here." }.joined(separator: " "))
        #expect(text.sentences.count == 300)
        for (index, sentence) in text.sentences.enumerated() {
            #expect(text.sentence(at: text.character(atHeight: text.height(at: sentence.range.location))) == index)
        }
        #expect(text.height(at: text.sentences[299].range.location) == 1)
        #expect(text.sentence(at: 0) == 0 && text.character(atHeight: .nan) == 0)
    }

    @Test("A sentence that would not fit is shown smaller, a short one as it is")
    func fits() {
        let text = text("Short.\n\n" + String(repeating: "word ", count: 58) + "end.")
        let room = CGSize(width: 300, height: 180)
        #expect(text.scale(of: text.sentences[0].range, toFit: room, leading: 8) == 1)
        let small = text.scale(of: text.sentences[1].range, toFit: room, leading: 8)
        #expect(small < 1 && small > 0.2)
    }

    @MainActor private final class Rig {
        let reader: ReaderGuidedTextViewController
        let holding = PageScreenTestHost()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 760))
        let chapter = HonbakoKit.Chapter(key: "one")

        init(_ unit: GuidedPlace.Unit, writing: String) {
            let manga = HonbakoKit.Manga(sourceKey: "guided-text", key: "book", title: "Guided")
            reader = ReaderGuidedTextViewController(source: nil, manga: manga, unit: unit)
            reader.host = holding
            let page = ChapterPage(sourceId: manga.sourceKey, chapterId: chapter.key, text: writing)
            reader.pageList.givesPages = { _ in [page] }
            window.rootViewController = reader
            window.isHidden = false
        }

        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private static let story = (1...40).map { "Day \($0) was calm. The boat went on." }.joined(separator: "\n\n")

    @Test("Turns go a sentence on and back, the place is told, and the chapter ends once")
    func stepsBySentence() async throws {
        let rig = Rig(.sentence, writing: Self.story)
        defer { rig.close() }
        await rig.reader.load(rig.chapter, at: 0)
        let count = try #require(rig.reader.place.text?.sentences.count)
        #expect(count == 80)
        #expect(rig.holding.heights.last == 0)
        rig.reader.turn(left: false)
        #expect(rig.reader.place.sentence == 1)
        #expect((rig.holding.heights.last ?? nil) ?? 0 > 0)
        rig.reader.turn(left: true)
        #expect(rig.reader.place.sentence == 0)

        let pages = try #require(rig.holding.lists.last?.count)
        for page in 1...pages {
            rig.reader.go(toPage: page)
            #expect(rig.reader.pageInFocus == page)
        }
        #expect(rig.reader.place.sentence == count - 1)
        #expect(rig.holding.heights.last == 1)
        #expect(rig.holding.finishes == 1)

        rig.reader.turn(left: false)
        #expect(rig.reader.children.contains { $0 is ReaderGuidedTextViewController.ChapterEnd })
        rig.reader.turn(left: true)
        #expect(!rig.reader.children.contains { $0 is ReaderGuidedTextViewController.ChapterEnd })
        #expect(rig.reader.place.sentence == count - 1, "Back from the end is the last sentence, not the one before")
    }

    @Test("Turns go a word on and back, and cross from one sentence into the next")
    func stepsByWord() async throws {
        let rig = Rig(.word, writing: Self.story)
        defer { rig.close() }
        await rig.reader.load(rig.chapter, at: 0)
        #expect(rig.reader.place.words.count == 4)
        for _ in 0..<4 { rig.reader.turn(left: false) }
        #expect(rig.reader.place.sentence == 1 && rig.reader.place.word == 0)
        rig.reader.turn(left: true)
        #expect(rig.reader.place.sentence == 0 && rig.reader.place.word == 3)
    }

    @Test("The page turns dark with the device, under ink that turns light")
    func followsNight() async throws {
        let rig = Rig(.word, writing: Self.story), before = ReadingPaper.systemStyle
        defer {
            ReadingPaper.systemStyle = before
            rig.close()
        }
        await rig.reader.load(rig.chapter, at: 0)
        ReadingPaper.systemStyle = .dark
        NotificationCenter.default.post(name: .init(ReadingPaper.setting), object: nil)
        try await Task.sleep(for: .milliseconds(100))
        var white: CGFloat = 1
        let page = try #require(rig.reader.view.subviews.first)
        #expect(page.backgroundColor?.getWhite(&white, alpha: nil) == true && white < 0.1)
    }

    @Test("The end of a chapter leads into the next one, and back into the end of the last")
    func crossesChapters() async throws {
        let rig = Rig(.sentence, writing: Self.story)
        defer { rig.close() }
        let next = HonbakoKit.Chapter(key: "two")
        rig.holding.chapters = [rig.chapter, next]
        await rig.reader.load(rig.chapter, at: .max)
        rig.reader.turn(left: false)
        rig.reader.turn(left: false)
        try await reach { rig.holding.entered.last == next && rig.reader.place.text != nil && rig.reader.place.sentence == 0 }
        rig.reader.turn(left: true)
        rig.reader.turn(left: true)
        try await reach { rig.holding.entered.last == rig.chapter && rig.reader.place.sentence == 79 }
    }

    @Test("Back from the end while the next chapter is on its way, the reader stays")
    func staysAfterAll() async throws {
        let rig = Rig(.sentence, writing: Self.story)
        defer { rig.close() }
        let next = HonbakoKit.Chapter(key: "two"), given = rig.reader.pageList.givesPages
        rig.holding.chapters = [rig.chapter, next]
        await rig.reader.load(rig.chapter, at: .max)
        var isAsked = false
        rig.reader.pageList.givesPages = { chapter in
            isAsked = true
            try? await Task.sleep(for: .milliseconds(300))
            return await given?(chapter) ?? []
        }
        rig.reader.turn(left: false)
        rig.reader.turn(left: false)
        try await reach { isAsked }
        rig.reader.turn(left: true)
        try await Task.sleep(for: .milliseconds(600))
        #expect(rig.holding.entered.isEmpty && rig.reader.place.sentence == 79)
    }

    @Test("Opened at its last sentence, a chapter is read once the reader goes on")
    func finishesAfterOpening() async throws {
        let rig = Rig(.sentence, writing: "One sentence.")
        defer { rig.close() }
        rig.holding.isOpeningBook = true
        await rig.reader.load(rig.chapter, at: 0)
        #expect(rig.holding.finishes == 0)
        rig.holding.isOpeningBook = false
        rig.reader.turn(left: false)
        #expect(rig.holding.finishes == 1)
    }

    @Test("It goes on where the screen before it was, also when nothing was written down")
    func followsTheScreenBefore() async throws {
        let rig = Rig(.sentence, writing: Self.story)
        defer { rig.close() }
        rig.reader.pageList.heightLeft = 0.5
        await rig.reader.load(rig.chapter, at: 3)
        #expect((38...41).contains(rig.reader.place.sentence))
        #expect(rig.reader.pageList.heightLeft == nil)
    }

    private func reach(here: SourceLocation = #_sourceLocation, _ goal: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !goal(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(goal(), sourceLocation: here)
    }

    @Test("Opened at its end, a text shows its last sentence")
    func opensAtEnd() async throws {
        let rig = Rig(.sentence, writing: Self.story)
        defer { rig.close() }
        await rig.reader.load(rig.chapter, at: .max)
        #expect(rig.reader.place.sentence == 79)
    }

    @Test("A larger type leaves the reader at the same words")
    func keepsItsPlace() async throws {
        try await PagedFixture.withOverrides(["Reader.textFontSize": 18]) {
            let rig = Rig(.word, writing: Self.story)
            defer { rig.close() }
            await rig.reader.load(rig.chapter, at: 0)
            for _ in 0..<6 { rig.reader.turn(left: false) }
            let place = (rig.reader.place.sentence, rig.reader.place.word), before = rig.reader.place.text?.text
            var changed = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            changed["Reader.textFontSize"] = 28
            UserDefaults.standard.setVolatileDomain(changed, forName: UserDefaults.argumentDomain)
            NotificationCenter.default.post(name: .init("Reader.textFontSize"), object: nil)
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while rig.reader.place.text?.text === before, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(rig.reader.place.text?.text !== before)
            #expect(rig.reader.place.sentence == place.0 && rig.reader.place.word == place.1)
        }
    }

    @Test("It plays on by itself, stops for a tap anywhere, and lets the screen sleep again")
    func plays() async throws {
        try await PagedFixture.withOverrides(["Reader.textWordsPerMinute": 600]) {
            let rig = Rig(.word, writing: Self.story)
            defer { rig.close() }
            let wasLit = UIApplication.shared.isIdleTimerDisabled
            await rig.reader.load(rig.chapter, at: 0)
            let play = try #require(rig.reader.view.subviews.compactMap { $0 as? UIButton }.first)
            play.sendActions(for: .primaryActionTriggered)
            #expect(rig.reader.place.isPlaying && UIApplication.shared.isIdleTimerDisabled)
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while rig.reader.place.sentence < 1, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(rig.reader.place.sentence >= 1)
            #expect(rig.reader.view.hitTest(CGPoint(x: 200, y: 300), with: nil) is UIControl, "The middle stops it too")
            let side = try #require(rig.reader.view.subviews.compactMap { $0 as? UIControl }.last { !($0 is UIButton) })
            let place = (rig.reader.place.sentence, rig.reader.place.word)
            side.sendActions(for: .touchUpInside)
            #expect(!rig.reader.place.isPlaying && UIApplication.shared.isIdleTimerDisabled == wasLit)
            #expect(rig.reader.place.sentence == place.0 && rig.reader.place.word == place.1, "The tap that stops it does not step")
        }
    }
}
