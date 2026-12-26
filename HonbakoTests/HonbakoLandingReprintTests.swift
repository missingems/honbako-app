@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct HonbakoLandingReprintTests {
    private func setting(layout: String) -> () -> Void {
        let original = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var defaults = original
        defaults["Reader.pagedPageLayout"] = layout
        UserDefaults.standard.setVolatileDomain(defaults, forName: UserDefaults.argumentDomain)
        return { UserDefaults.standard.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
    }

    @Test("A text reader turned while a book lands on it is printed with its pages laid out for the new screen")
    func textReaderPrintedForNewScreen() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let restore = setting(layout: "auto")
        defer { restore() }
        let chapter = HonbakoKit.Chapter(key: "landing-text")
        let manga = HonbakoKit.Manga(sourceKey: "landing-reprint-tests", key: UUID().uuidString, title: "Landing text")
        let holding = PageScreenTestHost()
        let reader = ReaderPagedTextViewController(source: nil, manga: manga)
        reader.host = holding
        reader.readingMode = .rtl
        let source = manga.sourceKey
        let content = (0..<90).map { "Paragraph \($0). " + String(repeating: "Plain text fills several lines. ", count: 8) }
            .joined(separator: "\n\n")
        reader.pageList.givesPages = { chapter in
            [.init(sourceId: source, chapterId: chapter.key, text: content)]
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        window.rootViewController = reader
        window.isHidden = false
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        await reader.loadChapter(chapter, startPage: 0)
        try #require(reader.pairsPages, "Laid out wide, two pages show side by side")
        let screen = CGSize(width: 600, height: 900)
        let printed = try #require(await HonbakoGridViewController.printStaged(reader, in: window, for: screen,
            spreads: HonbakoBookSpreadCache(), rightToLeft: true))
        #expect(!reader.honbakoLaysOutPages, "Printed once its pages are laid out for the new screen")
        #expect(!printed.paired, "Laid out upright, one page shows: the book lands as one")
        let print = try #require(printed.print)
        #expect(HonbakoReaderLoadingViewController.printFits(print, screen: screen))
    }

    @Test("A paged reader turned while a book lands on it is printed for the new screen, and a print of the old shape is refused")
    func pagedReaderPrintedForNewScreen() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let restore = setting(layout: "auto")
        defer { restore() }
        let chapter = HonbakoKit.Chapter(key: "landing-paged")
        let manga = HonbakoKit.Manga(sourceKey: "landing-reprint-tests", key: UUID().uuidString, title: "Landing paged")
        let holding = PageScreenTestHost()
        let reader = ReaderPagedViewController(source: nil, manga: manga, temporaryPageStore: ReaderTemporaryPageStore())
        reader.host = holding
        reader.readingMode = .rtl
        reader.chapter = chapter
        let pages = (0..<6).map { index in
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 120), format: format).image { context in
                UIColor(white: CGFloat(index + 1) / 7, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 80, height: 120))
            }
            return ChapterPage(sourceId: manga.sourceKey, chapterId: chapter.key, index: index, image: image)
        }
        reader.pageList.show(pages, of: chapter)
        reader.pageList.givesPages = { _ in pages }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        window.rootViewController = reader
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...6)
        reader.view.layoutIfNeeded()
        let screen = CGSize(width: 600, height: 900)
        #expect(await HonbakoGridViewController.printStaged(reader, in: nil, for: screen,
            spreads: HonbakoBookSpreadCache(), rightToLeft: true) == nil)
        let printed = try #require(await HonbakoGridViewController.printStaged(reader, in: window, for: screen,
            spreads: HonbakoBookSpreadCache(), rightToLeft: true))
        let print = try #require(printed.print)
        #expect(HonbakoReaderLoadingViewController.printFits(print, screen: screen))
        #expect(window.bounds.size == screen, "Its window is laid out for the new screen")
        #expect(printed.paired == reader.pairsPages)
    }

    @Test("A paged reader's spread composed away from the main thread matches its rendered print",
          arguments: [("spread", UIUserInterfaceStyle.light), ("spread", .dark), ("wide", .light), ("blank", .light)])
    func composedSpreadPrint(shape: String, style: UIUserInterfaceStyle) async throws {
        let restore = setting(layout: "auto")
        defer { restore() }
        let chapter = HonbakoKit.Chapter(key: "composed-\(shape)")
        let manga = HonbakoKit.Manga(sourceKey: "landing-reprint-tests", key: UUID().uuidString, title: "Composed spread")
        let holding = PageScreenTestHost()
        let reader = ReaderPagedViewController(source: nil, manga: manga, temporaryPageStore: ReaderTemporaryPageStore())
        reader.host = holding
        reader.readingMode = .rtl
        reader.chapter = chapter
        let count = shape == "blank" ? 1 : 6
        let pages = (0..<count).map { index in
            let size = shape == "wide" && index == 0 ? CGSize(width: 480, height: 340) : CGSize(width: 240, height: 340)
            return ChapterPage(sourceId: manga.sourceKey, chapterId: chapter.key, index: index,
                                image: HonbakoLeafPrintComposerTests.pageArt(size: size, colour: index % 2 == 1))
        }
        reader.pageList.show(pages, of: chapter)
        reader.pageList.givesPages = { _ in pages }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = style
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.add(child: reader)
        reader.view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        reader.view.autoresizingMask = []
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...count)
        reader.honbakoMove(toCanonicalPage: 1)
        for _ in 0..<5 {
            window.layoutIfNeeded(); reader.view.setNeedsLayout(); reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        let ready = ContinuousClock.now + .seconds(3)
        while !reader.honbakoReadyForOpening, ContinuousClock.now < ready { try await Task.sleep(for: .milliseconds(20)) }
        func images(in view: UIView) -> Int {
            ((view as? UIImageView)?.image == nil ? 0 : 1) + view.subviews.reduce(0) { $0 + images(in: $1) }
        }
        let shown = { images(in: reader.view) }
        let deadline = ContinuousClock.now + .seconds(5)
        while shown() == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(400))
        reader.view.layoutIfNeeded()
        try #require(shown() > 0, "Its pages are on screen")
        let scale = reader.view.traitCollection.displayScale
        let made = HonbakoLeafPrintComposer.recipe(of: reader.view, clip: CGPath(rect: reader.view.bounds, transform: nil),
                                                   scale: scale, paper: nil)
        #if DEBUG
        let declined = HonbakoLeafPrintComposer.debugDeclined ?? "?"
        #else
        let declined = "?"
        #endif
        let recipe = try #require(made, "The reader reads as layers (declined: \(declined))")
        let reference = try #require(HonbakoBookSpreadCache.render(reader.view))
        let composed = await Task.detached { HonbakoLeafPrintComposer.render(recipe) }.value
        let paper = try #require(HonbakoBookSpreadCache.render(UIView(frame: reader.view.bounds)))
        let blank = try HonbakoLeafPrintComposerTests.difference(reference, paper)
        #expect(blank.over2 > blank.count / 10, "The pages' ink shows in the print")
        let difference = try HonbakoLeafPrintComposerTests.difference(composed, reference)
        print(String(format: "SPREAD PRINT %@ %ld worst %d, over 2 levels %d of %d, mean %.3f", shape, style.rawValue,
                     difference.worst, difference.over2, difference.count, difference.mean))
        #expect(difference.over2 <= difference.count / 100)
        #expect(difference.mean < 0.5)
    }

    @Test("A book laid out again on its way turns only as many leaves as it has pages for, unless they are already in the air")
    func relandingTrimsLeaves() throws {
        let full = HonbakoBookOpeningChoreography(readingFraction: 0.5, rightToLeft: true, pageCount: 200, hold: 0.05)
        try #require(full.leafCount >= 3)
        let printable = HonbakoBookRiffleStageView.printableLeaves(pages: 3, paired: false)
        let shut = HonbakoReaderLoadingViewController.relanding(full, earlierPages: 3, paired: false, at: 0)
        #expect(shut.leafCount == printable, "Still shut: the leaves with no page to show are left out")
        #expect(HonbakoReaderLoadingViewController.relanding(full, earlierPages: nil, paired: false, at: 0) == full,
                "Without pages known, as many as before")
        let turning = try #require(stride(from: 0.0, to: full.duration, by: 1.0 / 60)
            .first { full.pose(atTime: $0).leaves.contains { $0 > 0.05 } })
        #expect(HonbakoReaderLoadingViewController.relanding(full, earlierPages: 3, paired: false, at: turning) == full,
                "A leaf already in the air goes on")
    }
}
