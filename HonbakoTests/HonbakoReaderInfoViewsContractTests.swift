@testable import Honbako
import AsyncDisplayKit
import HonbakoKit
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderInfoViewsContractTests {
    @Test("The info page is a chapter boundary filling the whole view")
    func infoPageLayout() throws {
        let chapter = HonbakoKit.Chapter(key: "c1", chapterNumber: 3)
        let view = ReaderInfoPageView(.init(side: .next, from: chapter))
        #expect(view.crossing.side == .next)
        #expect(view.crossing.from == chapter)
        #expect(view.crossing.to == nil)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        view.layoutIfNeeded()
        let boundary = try #require(view.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first)
        #expect(view.subviews.count == 1)
        #expect(boundary.frame == view.bounds)
        #expect(boundary.accessibilityIdentifier == "Honbako.Reader.ChapterBoundary")
        #expect(boundary.titleLabel.text == "You’ve Reached the End",
                "The initial state is shown without a later update: nothing follows chapter 3")
    }

    @Test("Titles: the next page names the current chapter, the previous page names the previous chapter")
    func infoPageTitles() throws {
        let next = ReaderInfoPageView(.init(side: .next))
        #expect(title(next) == "You’ve Reached the End", "No chapter follows: the end of the book")
        next.crossing.to = HonbakoKit.Chapter(key: "c13", chapterNumber: 13)
        #expect(title(next) == "Chapter End", "No current chapter yet")
        next.crossing.from = HonbakoKit.Chapter(key: "c12", chapterNumber: 12)
        #expect(title(next) == "Chapter 12 End")
        next.crossing.to = HonbakoKit.Chapter(key: "c14", chapterNumber: 14)
        #expect(title(next) == "Chapter 12 End", "The destination does not change the next page's title")
        next.crossing.from = HonbakoKit.Chapter(key: "c12.5", chapterNumber: 12.5)
        #expect(title(next) == "Chapter 12.5 End")
        next.crossing.from = HonbakoKit.Chapter(key: "special", title: "Special")
        #expect(title(next) == "Chapter End", "A chapter without a number")

        let previous = ReaderInfoPageView(.init(side: .previous, from: HonbakoKit.Chapter(key: "c5", chapterNumber: 5)))
        #expect(title(previous) == "The Beginning", "No previous chapter")
        previous.crossing.to = HonbakoKit.Chapter(key: "c4", chapterNumber: 4)
        #expect(title(previous) == "Chapter 4 End")
        previous.crossing.to = HonbakoKit.Chapter(key: "extra")
        #expect(title(previous) == "Chapter End")

        let boundary = try #require(next.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first)
        #expect(boundary.detailLabel.isHidden)
        #expect(boundary.continueButton.isHidden, "The continue button is never shown on an info page")
    }

    @Test("A continue action reaches the boundary only until the next chapter update clears it")
    func infoPageContinue() throws {
        let view = ReaderInfoPageView(.init(side: .next))
        let boundary = try #require(view.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first)
        var continued = 0
        view.honbakoContinue = { continued += 1 }
        boundary.continueButton.sendActions(for: .touchUpInside)
        #expect(continued == 1)
        view.crossing.to = HonbakoKit.Chapter(key: "n", chapterNumber: 2)
        boundary.continueButton.sendActions(for: .touchUpInside)
        #expect(continued == 1, "Pinned: a chapter update drops the continue action")
        #expect(view.honbakoContinue != nil, "The view still reports the closure it was given")
    }

    @Test("The text theme colours the info page and its boundary, so a dark theme never flashes paper")
    func infoPageTextTheme() throws {
        let view = ReaderInfoPageView(.init(side: .previous))
        let boundary = try #require(view.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first)
        #expect(boundary.backgroundColor == HonbakoPaperSurface.backgroundColor, "Manga boundaries stay on paper")
        view.applyTextTheme()
        #expect(view.backgroundColor == ReadingPaper.shownGround)
        #expect(view.subviews.count == 1, "No legacy labels or stacks are kept beside the boundary")
        #expect(boundary.backgroundColor == ReadingPaper.shownGround)
        #expect(boundary.titleLabel.textColor == ReadingPaper.shownInk)
    }

    @Test("The end of the last chapter says so and offers to close the book")
    func infoPageFinishedBook() throws {
        let view = ReaderInfoPageView(.init(side: .next, from: HonbakoKit.Chapter(key: "c9", chapterNumber: 9)))
        let boundary = try #require(view.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first)
        func closeButton() -> UIView? { boundary.findSubview(identifier: "Honbako.Reader.FinishedBookClose") }
        #expect(boundary.titleLabel.text == "You’ve Reached the End")
        #expect(!boundary.detailLabel.isHidden)
        #expect(closeButton()?.isHidden == false)
        #expect(boundary.continueButton.isHidden)
        view.crossing.to = HonbakoKit.Chapter(key: "c10", chapterNumber: 10)
        #expect(boundary.titleLabel.text == "Chapter 9 End")
        #expect(boundary.detailLabel.isHidden)
        #expect(closeButton()?.isHidden == true)
    }

    @Test("Transition node titles: next transitions name the finished chapter, like the paged info page")
    func transitionNodeTitles() throws {
        let from = HonbakoKit.Chapter(key: "c5", chapterNumber: 5)
        let to = HonbakoKit.Chapter(key: "c6", chapterNumber: 6)
        #expect(try boundary(ReaderChapterCrossing(side: .next, from: from, to: to)).titleLabel.text == "Chapter 5 End",
                "The finished chapter is the one the reader leaves")
        #expect(try boundary(ReaderChapterCrossing(side: .next, from: from, to: nil)).titleLabel.text == "You’ve Reached the End",
                "Nothing follows the last chapter")
        #expect(try boundary(ReaderChapterCrossing(side: .next, from: HonbakoKit.Chapter(key: "extra"), to: to)).titleLabel.text
                == "Chapter End", "A finished chapter without a number")
        #expect(try boundary(ReaderChapterCrossing(side: .previous, from: from, to: nil)).titleLabel.text == "The Beginning")
        #expect(try boundary(ReaderChapterCrossing(side: .previous, from: from, to: HonbakoKit.Chapter(key: "c4", chapterNumber: 4)))
            .titleLabel.text == "Chapter 4 End")
        #expect(try boundary(ReaderChapterCrossing(side: .next, from: from, to: to)).continueButton.isHidden)
    }

    @Test("The transition is read when the node's view is made; later changes are not shown")
    func transitionNodeSnapshot() throws {
        let node = ReaderTransitionNode(ReaderChapterCrossing(side: .previous, from: HonbakoKit.Chapter(key: "a"), to: nil))
        let view = try boundary(in: node)
        #expect(view.titleLabel.text == "The Beginning")
        node.crossing = ReaderChapterCrossing(side: .previous, from: HonbakoKit.Chapter(key: "a"),
                                     to: HonbakoKit.Chapter(key: "b", chapterNumber: 9))
        node.setNeedsLayout()
        node.layoutIfNeeded()
        #expect(view.titleLabel.text == "The Beginning")
    }

    @Test("The transition node forwards the boundary's continue action, even when set after its view exists")
    func transitionNodeContinue() throws {
        let node = ReaderTransitionNode(ReaderChapterCrossing(side: .next, from: HonbakoKit.Chapter(key: "a"), to: nil))
        let view = try boundary(in: node)
        var continued = 0
        node.honbakoContinue = { continued += 1 }
        view.continueButton.sendActions(for: .touchUpInside)
        #expect(continued == 1)

        let wrapper = StripJointCell(ReaderChapterCrossing(side: .next, from: HonbakoKit.Chapter(key: "a"), to: nil), margins: SideMargins(), isSeam: false)
        #expect(wrapper.crossing.side == .next)
        #expect(wrapper.crossing.from?.key == "a")
        #expect(wrapper.crossing.to == nil)
    }

    @Test("Markdown view defaults: system font 18, line spacing 8, horizontal padding 16, primary colour")
    func markdownDefaults() {
        let view = MarkdownView("Text")
        #expect(view.style.typeface == "System")
        #expect(view.style.size == 18)
        #expect(view.style.leading == 8)
        #expect(view.style.margin == 16)
        #expect(view.style.ink == nil)
        let custom = MarkdownView("Text", style: .init(typeface: "Georgia", size: 21, leading: 4, margin: 30, ink: .red))
        #expect(custom.style.typeface == "Georgia" && custom.style.size == 21 && custom.style.leading == 4)
        #expect(custom.style.margin == 30 && custom.style.ink == .red)
    }

    @Test("Markdown text grows taller with more text and is padded on both sides")
    func markdownLayout() {
        func height(_ text: String, padding: CGFloat = 16) -> CGFloat {
            let host = UIHostingController(rootView: MarkdownView(text, style: .init(margin: padding)))
            return host.sizeThatFits(in: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)).height
        }
        let short = height("One line.")
        let long = height(Array(repeating: "A longer paragraph of words that wraps.", count: 12).joined(separator: "\n\n"))
        #expect(short > 0)
        #expect(long > short * 4)
        #expect(height("A paragraph that wraps once the side padding grows wide enough to matter here.", padding: 120)
                > height("A paragraph that wraps once the side padding grows wide enough to matter here.", padding: 0))
    }

    @Test("Replacing a hosted markdown view with new text shows the new text")
    func markdownTextFollowsRootView() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        let long = Array(repeating: "A longer paragraph of words that wraps.", count: 12).joined(separator: "\n\n")
        let host = UIHostingController(rootView: MarkdownView("Short."))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let fitting = CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let first = host.sizeThatFits(in: fitting).height
        host.rootView = MarkdownView(long)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let replaced = host.sizeThatFits(in: fitting).height
        let fresh = UIHostingController(rootView: MarkdownView(long)).sizeThatFits(in: fitting).height
        #expect(fresh > first * 4)
        #expect(replaced > first * 4, "first \(first), replaced \(replaced), fresh \(fresh)")
    }

    private func title(_ view: ReaderInfoPageView) -> String? {
        view.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first?.titleLabel.text
    }

    private func boundary(_ crossing: ReaderChapterCrossing) throws -> HonbakoChapterBoundaryView {
        try boundary(in: ReaderTransitionNode(crossing))
    }

    private func boundary(in node: ReaderTransitionNode) throws -> HonbakoChapterBoundaryView {
        node.frame = CGRect(x: 0, y: 0, width: 320, height: 280)
        node.setNeedsLayout()
        node.layoutIfNeeded()
        _ = node.view
        node.view.layoutIfNeeded()
        return try #require(descendants(node.view).compactMap { $0 as? HonbakoChapterBoundaryView }.first)
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}

private extension UIView {
    func findSubview(identifier: String) -> UIView? {
        for subview in subviews {
            if subview.accessibilityIdentifier == identifier { return subview }
            if let found = subview.findSubview(identifier: identifier) { return found }
        }
        return nil
    }
}
