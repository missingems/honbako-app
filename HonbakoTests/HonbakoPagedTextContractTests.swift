@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPagedTextContractTests {
    @Test("Two-page text navigation reports the right leaf")
    func spreadReports() async throws {
        let rig = PagedTextRig(layout: "double")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)

        let pages = try #require(rig.holding.lists.last)
        #expect(rig.reader.hasPaginated)
        try #require(pages.count > 4)
        for (index, page) in pages.enumerated() {
            #expect(page.index == index)
            #expect(page.text == "page")
            #expect(page.chapterKey == rig.chapter.key)
            #expect(page.sourceKey == rig.manga.sourceKey)
        }
        let pager = try rig.pager()
        #expect((pager is HonbakoPageCurlViewController) != UIAccessibility.isReduceMotionEnabled)
        #expect(pager.navigationOrientation == .horizontal)
        #expect(spread(in: pager) == [0, 1])
        #expect(rig.holding.pages.last == 2)

        #expect(rig.reader.strip.isInView?(2) == true && rig.reader.strip.isInView?(4) == false)
        rig.reader.go(toPage: 4)
        #expect(spread(in: pager) == [2, 3])
        #expect(rig.holding.pages.last == 4)
        let expectedPosition = 3.0 / Double(pages.count - 1)
        #expect(rig.holding.heights.last == expectedPosition)
    }

    @Test("The page scrubber shows each text page as printed, and prints again in a new font")
    func scrubberPrints() async throws {
        let rig = PagedTextRig(layout: "single")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        let count = try #require(rig.holding.lists.last?.count)
        try #require(count > 2)

        let first = try #require(await rig.reader.scrubberPreview(1, forHover: false))
        let second = try #require(await rig.reader.scrubberPreview(2, forHover: false))
        let hover = try #require(await rig.reader.scrubberPreview(1, forHover: true))
        #expect(abs(first.size.width * first.scale - 240) < 1)
        #expect(abs(hover.size.width * hover.scale - 720) < 1)
        #expect(first.pngData() != second.pngData())
        #expect(await rig.reader.scrubberPreview(0, forHover: false) == nil)
        #expect(await rig.reader.scrubberPreview(count + 1, forHover: false) == nil)

        #expect(await rig.reader.scrubberPreview(1, forHover: false) === first, "A page is printed once per layout")
        rig.close()

        let georgia = PagedTextRig(layout: "single", font: "Georgia")
        defer { georgia.close() }
        await georgia.reader.loadChapter(georgia.chapter, startPage: 0)
        let reprinted = try #require(await georgia.reader.scrubberPreview(1, forHover: false))
        #expect(reprinted.pngData() != first.pngData())
    }

    @Test("Small prints are eight bits a colour, and only so many are kept")
    func scrubberMemory() async throws {
        let rig = PagedTextRig(layout: "single")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        let count = try #require(rig.holding.lists.last?.count)
        try #require(count > 14)
        for place in 1...count { _ = await rig.reader.scrubberPreview(place, forHover: true) }
        let kept = (1...count).compactMap { rig.reader.cachedScrubberPreview($0, forHover: true) }
        let last = try #require(kept.last)
        #expect(last.cgImage?.bitsPerPixel == 32)
        #expect(kept.map(TextPagePrints.cost(of:)).reduce(0, +) <= 32 << 20)
        #expect(kept.count < count)
        let cancelled = Task { await rig.reader.scrubberPreview(1, forHover: true) }
        cancelled.cancel()
        #expect(await cancelled.value == nil || rig.reader.cachedScrubberPreview(1, forHover: true) != nil)
    }

    @Test("Scrubbing turns the leaves to the page that was chosen", arguments: ["single", "double"], [12, 3])
    func scrubTurns(layout: String, place: Int) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let rig = PagedTextRig(layout: layout, scene: scene)
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        try #require((rig.holding.lists.last?.count ?? 0) >= 12)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let pager = try #require(try rig.pager() as? HonbakoPageCurlViewController)
        let strip = rig.reader.strip
        let order = try #require(strip.order?())
        #expect(order.pairs.first == (layout == "double" ? [1, 2] : [1]))
        #expect(order.pairs.flatMap { $0 } == Array(1...order.count))
        for wanted in [place, 1] {
            let glide = Task { await strip.glides?(wanted) }
            let begins = ContinuousClock.now.advanced(by: .seconds(4))
            while !pager.isTurning, ContinuousClock.now < begins { try await Task.sleep(for: .milliseconds(5)) }
            #expect(pager.isTurning, "The book turns its leaves")
            #expect(!rig.reader.isStill && rig.reader.strip.isInView?(wanted) == false)
            #expect(await glide.value == true)
            #expect(rig.reader.isStill && rig.reader.strip.isInView?(wanted) == true)
            let shown = try #require(pager.viewControllers?.first)
            let sides = (shown as? ReaderBookSpreadViewController)?.leaves ?? [shown]
            #expect(sides.allSatisfy { ($0 as? TextLeafViewController)?.isPassed == false }, "It ends on a page to read")
        }
    }

    @Test("A turn to a scrubbed page that is cut short still ends there", arguments: ["stop", "cancel", "resize", "close"])
    func scrubCutShort(by cut: String) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let rig = PagedTextRig(layout: "double", scene: scene)
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let pager = try #require(try rig.pager() as? HonbakoPageCurlViewController)
        let glide = Task { await rig.reader.glide(toPage: 11) }
        let begins = ContinuousClock.now.advanced(by: .seconds(4))
        while !pager.isTurning, ContinuousClock.now < begins { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(120))
        switch cut {
        case "stop": rig.reader.stopMoving()
        case "cancel": glide.cancel()
        case "resize": rig.resize(to: CGSize(width: 860, height: 560))
        default: rig.reader.abandonOpening()
        }
        let came = await glide.value
        #expect(came == (cut != "close"))
        #expect(rig.reader.isStill)
        guard cut != "close", cut != "resize" else { return }
        #expect(rig.reader.strip.isInView?(11) == true)
        #expect(spread(in: pager) == [10, 11])
    }

    @Test("An opening book has the pages before its place to turn, nearest first")
    func pagesPassed() async throws {
        let rig = PagedTextRig(layout: "double")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        #expect(rig.reader.pagesPassed(limit: 20)?.isEmpty == true)
        rig.reader.go(toPage: 9)
        let waits = ContinuousClock.now.advanced(by: .seconds(8))
        while rig.reader.awaitsPassedPages, ContinuousClock.now < waits { try await Task.sleep(for: .milliseconds(10)) }
        let passed = try #require(rig.reader.pagesPassed(limit: 20))
        #expect(passed.count == 8)
        #expect(Set(passed.compactMap { $0.pngData() }).count == 8, "Each is its own page")
        #expect(rig.reader.pagesPassed(limit: 3)?.count == 3)
        let one = try #require(passed.first)
        #expect(abs(one.size.width / one.size.height - 450.0 / 600) < 0.01, "It has the shape of a leaf")
    }

    @Test("Keys quicker than a page can slide turn a page each and never cut one short")
    func quickKeys() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let rig = PagedTextRig(layout: "single", size: CGSize(width: 450, height: 700), scene: scene)
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        let count = try #require(rig.holding.lists.last?.count)
        try #require(count > 6)
        let pager = try rig.pager()
        try #require(!(pager is HonbakoPageCurlViewController))
        rig.holding.shown.removeAll()
        for _ in 0..<5 {
            rig.reader.turn(left: false)
            try await Task.sleep(for: .milliseconds(70))
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while rig.holding.pages.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(rig.holding.pages == [6], "Told once, when the last page rests")
        #expect(pager.view.subviews.allSatisfy { $0 is UIScrollView }, "No print is left over the page")
    }

    @Test("Text fonts resolve by family, including faces whose names differ from their family")
    func textFonts() {
        #expect(ReaderTextFont.values().prefix(2) == [ReaderTextFont.system, ReaderTextFont.serif])
        let system = UIFont.systemFont(ofSize: 18)
        #expect(ReaderTextFont.font(for: ReaderTextFont.system, size: 18).familyName == system.familyName)
        #expect(ReaderTextFont.font(for: ReaderTextFont.serif, size: 18).familyName != system.familyName)
        #expect(ReaderTextFont.font(for: "Georgia", size: 18).familyName == "Georgia")
        if UIFont.familyNames.contains("Hiragino Mincho ProN") {
            #expect(ReaderTextFont.font(for: "Hiragino Mincho ProN", size: 18).familyName == "Hiragino Mincho ProN")
        }
        #expect(ReaderTextFont.font(for: "No Such Family", size: 18).familyName == system.familyName)
        #expect(ReaderTextFont.font(for: "Georgia", size: 22).pointSize == 22)
    }

    @Test("Book pages turn on the manga reader's paper, and slide when Reduce Motion is on")
    func pageCurl() {
        #expect(ReaderPagedTextViewController.makePager(reduceMotion: false) is HonbakoPageCurlViewController)
        let slide = ReaderPagedTextViewController.makePager(reduceMotion: true)
        #expect(!(slide is HonbakoPageCurlViewController))
        #expect(slide.transitionStyle == .scroll)
    }

    @Test("With page transitions off, a swipe turns at once and VoiceOver can still turn pages")
    func transitionsOff() async throws {
        let rig = PagedTextRig(layout: "single")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        let pager = try rig.pager()
        let drags = { pager.gestureRecognizers.filter { !($0 is UITapGestureRecognizer) } }
        let swipes = { rig.reader.view.gestureRecognizers?.compactMap { $0 as? UISwipeGestureRecognizer } ?? [] }
        #expect(pager.dataSource === rig.reader)
        #expect(drags().allSatisfy { $0.isEnabled })
        #expect(!swipes().isEmpty && swipes().allSatisfy { !$0.isEnabled })

        var defaults = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults["Reader.animatePageTransitions"] = false
        UserDefaults.standard.setVolatileDomain(defaults, forName: UserDefaults.argumentDomain)
        NotificationCenter.default.post(name: Notification.Name("Reader.animatePageTransitions"), object: nil)
        #expect(pager.dataSource === rig.reader, "VoiceOver's page actions read the data source")
        #expect(drags().allSatisfy { !$0.isEnabled })
        #expect(swipes().allSatisfy { $0.isEnabled })
        rig.reader.turn(left: false)
        #expect((pager.viewControllers?.first as? TextLeafViewController)?.sheets.first?.index == 1)
        #expect(rig.holding.pages.last == 2)

        defaults["Reader.animatePageTransitions"] = true
        UserDefaults.standard.setVolatileDomain(defaults, forName: UserDefaults.argumentDomain)
        NotificationCenter.default.post(name: Notification.Name("Reader.animatePageTransitions"), object: nil)
        #expect(drags().allSatisfy { $0.isEnabled })
        #expect(swipes().allSatisfy { !$0.isEnabled })
    }

    @Test("Every word cut for a page is shown on it, in Japanese too", arguments: [
        "星を待つ駅で、誰かが本を読んでいる。", "She waited at the station, reading. ", "駅で she waited, 星を reading 読んでいる。"
    ])
    func wholePages(words: String) throws {
        let style = TypeStyle(), text = String(repeating: words, count: 60)
        for height in stride(from: CGFloat(300), through: 700, by: 7) {
            let page = CGSize(width: 330, height: height), column = style.column(on: page)
            let sheets = Typesetter(style: style, ink: .label).sheets(of: text, on: page)
            for sheet in sheets.prefix(2) {
                let leaf = TextSheetView(sheet, isLeftHand: true)
                let margins = UIEdgeInsets(top: style.headMargin, left: style.sideMargin, bottom: style.headMargin, right: style.sideMargin)
                leaf.lay(in: CGRect(origin: .zero, size: page), insets: margins)
                leaf.layoutIfNeeded()
                let shown = try #require(leaf.words)
                let layout = shown.layoutManager
                let seen = layout.characterRange(forGlyphRange: layout.glyphRange(for: shown.textContainer), actualGlyphRange: nil)
                #expect(seen.length == sheet.text.length, "\(sheet.text.length - seen.length) letters lost at a height of \(height)")
                let foot = layout.usedRect(for: shown.textContainer).maxY
                #expect(foot <= column.height + style.leading + 2, "It ends \(foot - column.height) below at a height of \(height)")
            }
        }
    }

    @Test("A text page leaves the shade under the bars to the reader, so its print has no edge of one")
    func noShadeOfItsOwn() {
        let text = TextSheetView(TextSheet(index: 0, text: NSAttributedString(), range: NSRange()), isLeftHand: true).words!
        if #available(iOS 26.0, *) {
            for effect in [text.topEdgeEffect, text.bottomEdgeEffect, text.leftEdgeEffect, text.rightEdgeEffect] {
                #expect(effect.isHidden)
            }
        }
    }

    @Test("A jump lands even while a page is mid-turn")
    func jumpDuringTurn() async throws {
        let rig = PagedTextRig(layout: "single")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let pager = try #require(try rig.pager() as? HonbakoPageCurlViewController)
        let first = try #require(pager.viewControllers?.first)
        let next = try #require(rig.reader.pageViewController(pager, viewControllerAfter: first))
        pager.setViewControllers([next], direction: .forward, animated: true)
        #expect(pager.isTurning)
        rig.reader.move(toPage: 3, animated: false)
        #expect(!pager.isTurning)
        #expect((pager.viewControllers?.first as? TextLeafViewController)?.sheets.first?.index == 3)
        #expect(rig.holding.pages.last == 4)
    }

    @Test("A resting text page prepares its next turn, so the turn reuses every print", arguments: ["single", "double"])
    func preparedTurn(layout: String) async throws {
        let rig = PagedTextRig(layout: layout)
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let pager = try #require(try rig.pager() as? HonbakoPageCurlViewController)
        func turn() async throws -> (preparation: CFTimeInterval, reused: Int) {
            let shown = try #require(pager.viewControllers?.first)
            let next = try #require(rig.reader.pageViewController(pager, viewControllerAfter: shown))
            #expect(next === rig.reader.pageViewController(pager, viewControllerAfter: shown),
                    "One controller per page while the pagination stands")
            pager.setViewControllers([next], direction: .forward, animated: true)
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            while pager.isTurning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            return try #require(pager.debugLastTurn)
        }
        pager.didReceiveMemoryWarning()
        let cold = try await turn()
        let passes = pager.debugPrewarmPasses
        let rest = ContinuousClock.now.advanced(by: .seconds(6))
        while pager.debugPrewarmPasses == passes, ContinuousClock.now < rest { try await Task.sleep(for: .milliseconds(20)) }
        let warm = try await turn()
        print("Text \(layout) turn preparation (Debug, simulator): cold \(Int(cold.preparation * 1000)) ms reused \(cold.reused)/3,"
              + " warm \(Int(warm.preparation * 1000)) ms reused \(warm.reused)/3")
        #expect(warm.reused == 3)
    }

    @Test("Two pages open like a book: a spine in the middle, each page turning on its own")
    func openBook() async throws {
        let rig = PagedTextRig(layout: "double")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: 0)
        let pager = try rig.pager()
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        #expect(pager is HonbakoPageCurlViewController)
        let book = try #require(pager.viewControllers?.first as? ReaderBookSpreadViewController)
        let sides = try #require(book.leaves as? [TextLeafViewController])
        #expect(sides.map(\.place) == [.left, .right])
        #expect(sides.map { $0.sheets.first?.index } == [0, 1])
        let next = try #require(rig.reader.pageViewController(pager, viewControllerAfter: book) as? ReaderBookSpreadViewController)
        #expect(next.leaves.compactMap { ($0 as? TextLeafViewController)?.sheets.first?.index } == [2, 3])
        let before = try #require(rig.reader.pageViewController(pager, viewControllerBefore: book) as? ReaderBookSpreadViewController)
        #expect(before.leaves.last is ReaderPagedTextViewController.ChapterTransitionViewController)

        let geometry = ReaderTextPageGeometry(size: CGSize(width: 951, height: 669),
                                              safeAreaInsets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84),
                                              usesDoublePages: true, halves: true, style: TypeStyle())
        for side in [TextLeafViewController.Place.left, .right] {
            let insets = TextLeafViewController.insets(side, width: 951 / 2, geometry: geometry)
            #expect(abs(951 / 2 - insets.left - insets.right - (geometry.pageSize.width - geometry.textInsets.left - geometry.textInsets.right)) < 0.01)
            #expect(insets.left >= geometry.textInsets.left)
            #expect(insets.right >= geometry.textInsets.right)
        }

        var defaults = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults["Reader.pagedPageLayout"] = "single"
        UserDefaults.standard.setVolatileDomain(defaults, forName: UserDefaults.argumentDomain)
        NotificationCenter.default.post(name: Notification.Name("Reader.pagedPageLayout"), object: nil)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while (try rig.pager().viewControllers?.first as? TextLeafViewController)?.place != .alone, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let single = try rig.pager()
        #expect(single is HonbakoPageCurlViewController)
        #expect((single.viewControllers?.first as? TextLeafViewController)?.place == .alone)
    }

    private func spread(in pager: UIPageViewController) -> [Int] {
        (pager.viewControllers ?? []).flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
            .flatMap { ($0 as? TextLeafViewController)?.sheets.map(\.index) ?? [] }
    }

    @Test("A text chapter boundary only opens its neighbor after advancing to the trigger")
    func boundaryHandoff() async throws {
        let rig = PagedTextRig(layout: "single")
        defer { rig.close() }
        await rig.reader.loadChapter(rig.chapter, startPage: Int.max)
        let total = try #require(rig.holding.lists.last?.count)
        let pager = try rig.pager()
        let final = try #require(pager.viewControllers?.first as? TextLeafViewController)
        #expect(final.sheets.map(\.index) == [total - 1])
        let lastReport = rig.holding.pages
        let boundary = try #require(rig.reader.pageViewController(pager, viewControllerAfter: final)
            as? ReaderPagedTextViewController.ChapterTransitionViewController)
        #expect(boundary.chapter == rig.next)
        let trigger = try #require(rig.reader.pageViewController(pager, viewControllerAfter: boundary)
            as? ReaderPagedTextViewController.ChapterGateViewController)
        #expect(trigger.chapterEnd === boundary)
        #expect(rig.reader.pageViewController(pager, viewControllerAfter: trigger) == nil)
        #expect(rig.holding.entered.isEmpty)

        pager.setViewControllers([boundary], direction: .forward, animated: false)
        rig.reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [final],
                                      transitionCompleted: true)
        #expect(rig.holding.pages == lastReport)
        #expect(rig.holding.entered.isEmpty)
        pager.setViewControllers([trigger], direction: .forward, animated: false)
        rig.reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [boundary],
                                      transitionCompleted: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while rig.holding.lists.last?.first?.chapterKey != rig.next.key, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(rig.holding.entered == [rig.next])
        let loadedChapter = rig.holding.lists.last?.first?.chapterKey
        #expect(loadedChapter == rig.next.key)
        #expect(rig.holding.pages.last == 1)
    }

    @Test("A staged text book opens after its first numbered leaf is mounted", arguments: ["paged", "scroll"])
    func stagedTextOpening(style: String) async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var settings = original
        settings["Reader.textReaderStyle"] = style
        defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }

        let manga = HonbakoKit.Manga(sourceKey: "text-opening", key: UUID().uuidString, title: "Text opening")
        let chapter = HonbakoKit.Chapter(key: "text-chapter")
        let startPage = style == "paged" ? 3 : 1
        let shell = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: startPage)
        shell.honbakoIsPreparingOpening = true
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 450, height: 700))
        window.rootViewController = shell
        window.isHidden = false
        defer {
            shell.abandonOpening()
            window.isHidden = true
            window.rootViewController = nil
        }

        let imageReader = try #require(shell.reader as? ReaderPagedViewController)
        let content = String(repeating: "A paragraph from the novel.\n\n", count: 120)
        imageReader.pageList.givesPages = { selected in
            [.init(sourceId: manga.sourceKey, chapterId: selected.key, text: content)]
        }
        #expect(await shell.honbakoWaitForOpening(imageWarmup: .zero))
        #expect(shell.pageInFocus == startPage)
    }

    @Test("Pages fill to their last whole line, start on a word, and never end on a heading")
    func fullPages() throws {
        let body = String(repeating: "The lamps along the street came on one at a time, and each made a small round room of light. ", count: 6)
        let markdown = (0..<12).map { "## Chapter \($0)\n\n\(body)\n\n\(body)" }.joined(separator: "\n\n")
        let typesetter = Typesetter()
        let size = CGSize(width: 320, height: 480)
        let leaves = typesetter.sheets(of: markdown, on: size)
        try #require(leaves.count > 4)
        let column = typesetter.style.column(on: size)
        for (index, leaf) in leaves.enumerated() {
            let text = leaf.text.string
            if index > 0 { #expect(text.first.map { !$0.isWhitespace } ?? false, "Page \(index) starts on a space") }
            let lastLine = text.trimmingCharacters(in: .newlines).components(separatedBy: "\n").last ?? ""
            #expect(!lastLine.hasPrefix("Chapter"), "Page \(index) ends on a heading")
            guard index < leaves.count - 1, !leaves[index + 1].text.string.hasPrefix("Chapter") else { continue }
            let used = leaf.text.boundingRect(with: CGSize(width: column.width, height: .greatestFiniteMagnitude),
                                                           options: [.usesLineFragmentOrigin], context: nil).height
            #expect(column.height - used < typesetter.style.size * 2.2, "Page \(index) leaves \(column.height - used)pt blank")
        }
    }

    @Test("Pagination covers the rendered UTF-16 text once, with consecutive zero-based page IDs")
    func renderedRangeCoverage() throws {
        let paragraphs = (0..<24).map { "## Chapter \($0)\n\nA **bold** line.👨‍👩‍👧‍👦 次の文です。 Café." }
        let markdown = paragraphs.joined(separator: "\n\n")
        let typesetter = Typesetter()
        let complete = try #require(typesetter.sheets(of: markdown, on: .zero).first)
        let leaves = typesetter.sheets(of: markdown, on: CGSize(width: 245, height: 230))
        try #require(leaves.count > 1)
        let rendered = leaves.map { $0.text.string }.joined()
        #expect(rendered == complete.text.string)
        var location = 0
        for (index, leaf) in leaves.enumerated() {
            #expect(leaf.index == index)
            #expect(leaf.range.location == location)
            #expect(leaf.range.length == leaf.text.length)
            #expect(leaf.range.length > 0)
            location = NSMaxRange(leaf.range)
        }
        #expect(location == complete.text.length)
        #expect(!complete.text.string.contains("**"))
    }

    @Test("Laying out a small window per page ends pages exactly where laying out the rest of the book does")
    func windowedPagination() throws {
        let body = String(repeating: "The lamps along the street came on one at a time, and each made a small round room of light. ", count: 9)
        let markdown = (0..<30).map { "## Chapter \($0)\n\n\(body)\n\n*\(body)*\n\n\(body)" }.joined(separator: "\n\n")
        let typesetter = Typesetter()
        let size = CGSize(width: 320, height: 480)
        let whole = typesetter.sheets(of: markdown, on: size, window: .max / 2)
        try #require(whole.count > 40)
        for window in [256, 4096] {
            let windowed = typesetter.sheets(of: markdown, on: size, window: window)
            #expect(windowed.map(\.range) == whole.map(\.range), "Window \(window)")
        }
    }
}

@MainActor
private final class PagedTextRig {
    let manga: HonbakoKit.Manga
    let chapter = HonbakoKit.Chapter(key: "paged-text-first")
    let next = HonbakoKit.Chapter(key: "paged-text-next")
    let reader: ReaderPagedTextViewController
    let holding: PageScreenTestHost
    private let window: UIWindow
    private let originalDefaults = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)

    init(layout: String, font: String? = nil, size: CGSize = CGSize(width: 900, height: 600), scene: UIWindowScene? = nil) {
        window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: size)
        manga = .init(sourceKey: "paged-text-tests", key: UUID().uuidString, title: "Paged text")
        var defaults = originalDefaults
        defaults["Reader.pagedPageLayout"] = layout
        defaults["Reader.animatePageTransitions"] = true
        if let font { defaults[ReaderTextFont.userDefaultsKey] = font }
        UserDefaults.standard.setVolatileDomain(defaults, forName: UserDefaults.argumentDomain)

        holding = PageScreenTestHost(chapters: [chapter, next])
        reader = ReaderPagedTextViewController(source: nil, manga: manga)
        reader.host = holding
        reader.readingMode = .rtl
        let source = manga.sourceKey
        let content = (0..<90).map { "Paragraph \($0). " + String(repeating: "Plain text fills several lines. ", count: 8) }
            .joined(separator: "\n\n")
        reader.pageList.givesPages = { chapter in
            [.init(sourceId: source, chapterId: chapter.key, text: content)]
        }
        window.rootViewController = reader
        window.isHidden = false
        window.layoutIfNeeded()
    }

    func pager() throws -> UIPageViewController {
        let pagers = reader.children.compactMap { $0 as? UIPageViewController }
        return try #require(pagers.first)
    }

    func resize(to size: CGSize) {
        window.frame.size = size
        window.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
        UserDefaults.standard.setVolatileDomain(originalDefaults, forName: UserDefaults.argumentDomain)
    }
}
