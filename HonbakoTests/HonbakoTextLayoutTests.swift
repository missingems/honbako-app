@testable import Honbako
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoTextLayoutTests {
    private let size = CGSize(width: 320, height: 480)

    private static func book(_ name: String = UUID().uuidString, parts: Int = 7) -> String {
        let body = String(repeating: "The lamps along the street came on *one at a time*, and each made a small round room of light. ", count: 7)
        return ReaderTextContents.encode((0..<parts).map { part in
            let sections = (0..<(part * 3 % 8 + 1)).map { "## Section \($0) of \(name)\n\n\(body)\n\n**Naïve** café, 雨が降る。\n\n\(body)" }
            return .init(title: "Part \(part)", markdown: part == 3 ? "" : sections.joined(separator: "\n\n"))
        })
    }

    private func source(_ text: String) -> ReaderTextLayout.Source {
        .init(text: text, pageSize: size, style: TypeStyle(), ink: .black)
    }

    private func isSame(_ a: [TextSheet], _ b: [TextSheet]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy {
            $0.index == $1.index && $0.range == $1.range && $0.text.isEqual(to: $1.text)
        }
    }

    @Test("Parts laid out side by side give the pages, places and contents of one after another", arguments: [1, 4])
    func partsSideBySide(atOnce: Int) async throws {
        let text = Self.book()
        let typesetter = Typesetter(style: TypeStyle(), ink: .black)
        var pages: [TextSheet] = [], contents: [ReaderTextLayout.ContentsEntry] = [], offset = 0
        for part in try #require(ReaderTextContents.decode(text)) where !part.markdown.isEmpty {
            let laid = typesetter.sheets(of: part.markdown, on: size, window: .max / 2)
            contents.append(.init(title: part.title, page: pages.count))
            for page in laid {
                pages.append(TextSheet(index: pages.count, text: page.text,
                                       range: NSRange(location: offset + page.range.location, length: page.range.length)))
            }
            offset += laid.last.map { NSMaxRange($0.range) } ?? 0
        }
        try #require(pages.count > ReaderTextPageLengths.leastPages)
        let made = try #require(await ReaderTextLayout.make(source(text), atOnce: atOnce))
        #expect(isSame(made.pages, pages))
        #expect(made.contents == contents)
        #expect(contents.map(\.title) == ["Part 0", "Part 1", "Part 2", "Part 4", "Part 5", "Part 6"], "An empty part has no page to open at")
    }

    @Test("A text without a contents list is laid out as one, and an empty one has no pages")
    func plainText() async throws {
        let text = String(repeating: "A paragraph from the novel \(UUID().uuidString).\n\n", count: 60)
        let made = try #require(await ReaderTextLayout.make(source(text)))
        #expect(made.contents.isEmpty)
        #expect(isSame(made.pages, Typesetter(style: TypeStyle(), ink: .black).sheets(of: text, on: size)))
        #expect(try #require(await ReaderTextLayout.make(source(""))).pages.isEmpty)
    }

    @Test("A layout is found again for the same text, page and settings, and for nothing else")
    func keptLayout() async throws {
        let cache = ReaderTextLayoutCache(), text = Self.book(parts: 2)
        #expect(cache.layout(for: source(text)) == nil)
        let made = try #require(await ReaderTextLayout.make(source(text), keepingIn: cache))
        let copy = String(decoding: Array(text.utf8), as: UTF8.self)
        let kept = try #require(cache.layout(for: source(copy)))
        #expect(kept.pages.first?.text === made.pages.first?.text)

        var bigger = TypeStyle()
        bigger.size += 1
        #expect(cache.layout(for: .init(text: text, pageSize: size, style: bigger, ink: .black)) == nil)
        #expect(cache.layout(for: .init(text: text, pageSize: size, style: TypeStyle(), ink: .white)) == nil)
        #expect(cache.layout(for: .init(text: text, pageSize: CGSize(width: 321, height: 480), style: TypeStyle(),
                                        ink: .black)) == nil)
        #expect(cache.layout(for: .init(text: text, pageSize: size, style: TypeStyle(), ink: .black, boldText: true)) == nil)
        #expect(cache.layout(for: source(text + " ")) == nil)
    }

    @Test("A layout stopped on its way is neither returned nor kept")
    func stoppedLayout() async {
        let cache = ReaderTextLayoutCache(), wanted = source(Self.book())
        let making = Task { await ReaderTextLayout.make(wanted, keepingIn: cache) }
        making.cancel()
        #expect(await making.value == nil)
        #expect(cache.layout(for: wanted) == nil)
    }

    private func layout(_ text: String, picture: CGSize? = nil) -> ReaderTextLayout {
        let content = NSMutableAttributedString(string: text)
        if let picture {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let attachment = NSTextAttachment()
            attachment.image = UIGraphicsImageRenderer(size: picture, format: format).image { _ in }
            content.append(NSAttributedString(attachment: attachment))
        }
        return ReaderTextLayout(pages: [TextSheet(index: 0, text: content,
                                                  range: NSRange(location: 0, length: content.length))], contents: [])
    }

    @Test("Kept layouts count for all they can hold, their pictures too, and never pass the limit")
    func keptWithinLimit() {
        let picture = CGSize(width: 100, height: 100), wide = CGSize(width: 200, height: 200)
        #expect(ReaderTextLayoutCache.bytes(of: layout("plain"), for: source("plain")) == 5 + 2 * 5)
        #expect(ReaderTextLayoutCache.bytes(of: layout("plain", picture: picture), for: source("plain")) == 5 + 2 * 6 + 40_000)

        let cache = ReaderTextLayoutCache(limit: 100_000)
        cache.keep(layout("one", picture: picture), for: source("one"))
        cache.keep(layout("two", picture: picture), for: source("two"))
        #expect(cache.layout(for: source("one")) != nil && cache.layout(for: source("two")) != nil)
        #expect(cache.layout(for: source("one")) != nil)
        cache.keep(layout("three", picture: picture), for: source("three"))
        #expect(cache.layout(for: source("two")) == nil)
        #expect(cache.layout(for: source("one")) != nil && cache.layout(for: source("three")) != nil)
        cache.keep(layout("four", picture: wide), for: source("four"))
        #expect(cache.layout(for: source("four")) == nil)
        #expect(cache.layout(for: source("one")) != nil && cache.layout(for: source("three")) != nil)
        cache.keep(layout("one", picture: picture), for: source("one"))
        #expect(cache.layout(for: source("one")) != nil && cache.layout(for: source("three")) != nil)
    }

    @Test("Three layouts are kept at most, and none once memory runs short")
    func keptUntilMemoryIsShort() {
        let center = NotificationCenter()
        let cache = ReaderTextLayoutCache(center: center)
        for text in ["one", "two", "three", "four"] { cache.keep(layout(text), for: source(text)) }
        #expect(cache.layout(for: source("one")) == nil)
        #expect(["two", "three", "four"].allSatisfy { cache.layout(for: source($0)) != nil })
        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(["two", "three", "four"].allSatisfy { cache.layout(for: source($0)) == nil })
    }

    @Test("Known page lengths give the same pages, and lengths that don't cover the text are not used")
    func knownLengths() throws {
        let markdown = try #require(ReaderTextContents.decode(Self.book(parts: 2))?.last?.markdown)
        let typesetter = Typesetter(style: TypeStyle(), ink: .black)
        let pages = typesetter.sheets(of: markdown, on: size)
        try #require(pages.count > 2)
        let lengths = pages.map(\.range.length)
        #expect(isSame(typesetter.sheets(of: markdown, on: size, lengths: lengths), pages))
        for wrong in [Array(lengths.dropLast()), lengths + [1], [0] + lengths, []] {
            #expect(isSame(typesetter.sheets(of: markdown, on: size, lengths: wrong), pages))
        }
    }

    @Test("A long book's page lengths are read back from disk, a short one leaves none")
    func lengthsOnDisk() async throws {
        let long = source(Self.book()), short = source("One page. \(UUID().uuidString)")
        #expect(ReaderTextPageLengths.read(for: long) == nil)
        let made = try #require(await ReaderTextLayout.make(long))
        let lengths = try #require(ReaderTextPageLengths.read(for: long))
        #expect(lengths.count == 6)
        #expect(lengths.flatMap { $0 } == made.pages.map(\.range.length))
        #expect(isSame(try #require(await ReaderTextLayout.make(long)).pages, made.pages))
        #expect(ReaderTextPageLengths.read(for: .init(text: long.text, pageSize: CGSize(width: 330, height: 480), style: long.style,
                                                      ink: .black)) == nil)
        _ = await ReaderTextLayout.make(short)
        #expect(ReaderTextPageLengths.read(for: short) == nil)
    }
}
