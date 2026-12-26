@testable import Honbako
import Foundation
import HonbakoKit
import SwiftUI
import Testing
import UIKit
import ZIPFoundation

@MainActor
@Suite(.serialized)
struct HonbakoScrollTextContractTests {
    @Test("Text pages give their own text and decode local archive entries as UTF-8")
    func pageText() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try Archive(url: url, accessMode: .create)
        let message = "章 — *hello*"
        try add(Data(message.utf8), at: "chapter.txt", to: archive)
        try add(Data([0xFF]), at: "invalid.txt", to: archive)

        var page = ChapterPage(sourceId: "text", chapterId: "1", imageURL: "chapter.txt", zipURL: url.absoluteString)
        #expect(page.writing() == message)
        page.content = .written("")
        #expect(page.writing() == "", "A page may be empty")
        for path in ["missing.txt", "invalid.txt"] {
            page.content = .packed(path, in: url)
            #expect(page.writing() == nil)
        }
        page.content = .drawn(UIImage())
        #expect(page.writing() == nil)
    }

    @Test("Text theme preserves preset order, settings keys and explicit appearance")
    func textTheme() {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let presets = ReadingPaper.allCases.map(\.rawValue)
        #expect(presets == ["default", "sepia", "paper", "gray", "eink"])
        #expect(ReadingPaper.setting == "Reader.textTheme")
        #expect(ReadingPaper.dayOrNight == "Reader.textAppearance")

        var overrides = saved
        overrides["Reader.textTheme"] = "unknown"
        overrides["Reader.textAppearance"] = "system"
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        #expect(ReadingPaper.chosen == .default)
        let device = ReadingPaper.systemStyle
        defer { ReadingPaper.systemStyle = device }
        #expect(ReadingPaper.followsSystem)
        for style in [UIUserInterfaceStyle.light, .dark, .unspecified] {
            ReadingPaper.systemStyle = style
            #expect(ReadingPaper.shownStyle == style)
        }
        ReadingPaper.systemStyle = .light
        #expect(ReadingPaper.shownGround == UIColor.systemBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))

        let backgrounds: [(ReadingPaper, Int, Int)] = [
            (.sepia, 0xFAF1E3, 0x3B3226), (.paper, 0xF2F1EC, 0x2E2E2B), (.gray, 0xD1D1D6, 0x414141)
        ]
        for (theme, light, dark) in backgrounds {
            overrides["Reader.textTheme"] = theme.rawValue
            for (style, expected, white) in [("light", light, false), ("dark", dark, true)] {
                overrides["Reader.textAppearance"] = style
                defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
                let expectedStyle: UIUserInterfaceStyle = white ? .dark : .light
                let expectedTextRGB: Int = white ? 0xFFFFFF : 0
                let backgroundRGB = rgb(ReadingPaper.shownGround)
                let text = ReadingPaper.shownInk
                let textRGB = rgb(text)
                let alphaError = abs(text.cgColor.alpha - 0.9)
                #expect(ReadingPaper.chosen == theme)
                #expect(ReadingPaper.shownStyle == expectedStyle)
                #expect(backgroundRGB == expected)
                #expect(textRGB == expectedTextRGB)
                #expect(alphaError < 0.001)
            }
        }
    }

    @Test("A scrolling text chapter reports real pages, estimates virtual pages and scrubs within its text")
    func openingAndSlider() async throws {
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            let manga = HonbakoKit.Manga(sourceKey: "scroll-text", key: "book", title: "Scrolling text")
            let chapter = HonbakoKit.Chapter(key: "chapter")
            let sourcePage = ChapterPage(sourceId: manga.sourceKey, chapterId: chapter.key,
                                       text: Array(repeating: "A paragraph of reader text.", count: 120).joined(separator: "\n\n"))
            let reader = ReaderTextViewController(source: nil, manga: manga)
            let holding = PageScreenTestHost()
            reader.host = holding
            reader.pageList.givesPages = { _ in [sourcePage] }
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 720))
            window.rootViewController = reader
            window.isHidden = false
            defer { window.isHidden = true; window.rootViewController = nil }

            await reader.loadInitialChapter(chapter, restorePosition: false)
            let mountedScroll = reader.view.subviews.compactMap { $0 as? UIScrollView }.first
            let scroll = try #require(mountedScroll)
            let realPages = [sourcePage]
            #expect(holding.lists.first == realPages)
            #expect(holding.entered.isEmpty)
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while (holding.lists.last?.count ?? 0) < 2, ContinuousClock.now < deadline {
                reader.view.setNeedsLayout()
                reader.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            let virtualPages = try #require(holding.lists.last)
            try #require(virtualPages.count > 1)
            let virtualPagesUseSource = virtualPages.allSatisfy { $0 == sourcePage }
            #expect(virtualPagesUseSource)

            let start = scroll.contentOffset.y
            let middle = (virtualPages.count + 1) / 2
            reader.go(toPage: middle)
            #expect(scroll.contentOffset.y > start || middle == 1)
            #expect(abs((holding.pages.last ?? 0) - middle) <= 1)
            #expect(holding.pages.last != nil)
            let height = try #require(holding.heights.last ?? nil, "How far down the text it went is told, to be saved")
            #expect(height > 0 && height < 1 || middle == 1)
        }
    }

    private func add(_ data: Data, at path: String, to archive: Archive) throws {
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { offset, size in
            let start = Int(offset)
            return data.subdata(in: start..<(start + size))
        }
    }

    private func rgb(_ color: UIColor) -> Int? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        let redByte = Int((red * 255).rounded())
        let greenByte = Int((green * 255).rounded())
        let blueByte = Int((blue * 255).rounded())
        return (redByte << 16) | (greenByte << 8) | blueByte
    }
}
