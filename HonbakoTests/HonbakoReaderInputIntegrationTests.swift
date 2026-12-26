@testable import Honbako
import HonbakoKit
import AsyncDisplayKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderInputIntegrationTests {
    @Test("Automatic in the book and in Settings uses the source's book or scrolling mode")
    func automaticUsesSourceMode() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        for (viewer, expected) in [(Viewer.vertical, ReadingMode.continuous), (.webtoon, .webtoon),
                                   (.leftToRight, .ltr), (.rightToLeft, .rtl)] {
            let manga = HonbakoKit.Manga(sourceKey: "sumi-input-test", key: "viewer-\(viewer.rawValue)",
                                          title: "Source reader", viewer: viewer)
            var values = saved
            values["General.incognitoMode"] = true
            values["Reader.readingMode"] = "auto"
            values["Reader.readingMode.\(manga.identifier)"] = "auto"
            defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
            let reader = ReaderViewController(source: nil, manga: manga, chapter: .init(key: "first"), startPage: 1)
            reader.honbakoIsPreparingOpening = true
            reader.loadViewIfNeeded()
            #expect(reader.readingMode == expected)
            if expected == .webtoon || expected == .continuous {
                let scroll = try #require(reader.reader as? StripViewController)
                #expect(scroll.readingMode == expected)
                #expect(scroll.scrollView.minimumZoomScale == 1 && scroll.scrollView.maximumZoomScale == 1)
                #expect(WebtoonFixture.doubleTapRecognizers(in: scroll.view).isEmpty)
            } else {
                #expect(reader.reader is ReaderPagedViewController)
            }
            reader.viewWillDisappear(false)
            #expect(reader.honbakoPendingHistorySave == nil)
            reader.honbakoIsPreparingOpening = false
            reader.take(.entered(.init(key: "second")))
            reader.take(.entered(.init(key: "third")))
            reader.viewWillDisappear(false)
            #expect(reader.honbakoPendingHistorySave == nil,
                    "Chapters selected before a page appears must not create bookmarks")
        }
    }

    @Test("A series' own choice picks its reader; the usual direction leaves that to the source")
    func ownModeWins() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let cases: [(Viewer, String, String, ReadingMode)] = [
            (.vertical, "default", "rtl", .continuous), (.webtoon, "default", "ltr", .webtoon),
            (.leftToRight, "rtl", "rtl", .rtl), (.rightToLeft, "ltr", "ltr", .ltr),
            (.leftToRight, "webtoon", "rtl", .webtoon), (.rightToLeft, "vertical", "ltr", .continuous),
            (.rightToLeft, "scroll", "auto", .webtoon), (.webtoon, "ltr", "auto", .ltr),
            (.rightToLeft, "default", "webtoon", .rtl),
            (.webtoon, "default", "rtl", .webtoon), (.vertical, "webtoon", "rtl", .webtoon),
            (.unknown, "webtoon", "rtl", .webtoon), (.unknown, "ltr", "webtoon", .ltr),
        ]
        for (index, (viewer, series, global, expected)) in cases.enumerated() {
            let manga = HonbakoKit.Manga(sourceKey: "sumi-input-test", key: "stale-mode-\(index)",
                                          title: "Stale reader", viewer: viewer)
            var values = saved
            values["General.incognitoMode"] = true
            values["Reader.readingMode"] = global
            values["Reader.readingMode.\(manga.identifier)"] = series
            defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
            let reader = ReaderViewController(source: nil, manga: manga, chapter: .init(key: "first"), startPage: 1)
            reader.honbakoIsPreparingOpening = true
            reader.loadViewIfNeeded()
            #expect(reader.readingMode == expected, "\(viewer) source with \(series)/\(global)")
            if expected == .webtoon || expected == .continuous {
                let scroll = try #require(reader.reader as? StripViewController)
                #expect(scroll.readingMode == expected)
                #expect(scroll.scrollView.minimumZoomScale == 1 && scroll.scrollView.maximumZoomScale == 1)
            } else {
                let paged = try #require(reader.reader as? ReaderPagedViewController)
                #expect(paged.readingMode == expected)
            }
            reader.setReadingMode(expected.scrolls ? "rtl" : "webtoon")
            #expect(reader.readingMode == (expected.scrolls ? .rtl : .webtoon), "\(viewer) source")
            #expect((reader.reader is StripViewController) != expected.scrolls)
            reader.viewWillDisappear(false)
            #expect(reader.honbakoPendingHistorySave == nil)
        }
        #expect(ReadingMode.resolve(series: "rtl", default: "auto", source: .webtoon) == .rtl)
        #expect(ReadingMode.resolve(series: "rtl", default: "auto", source: .webtoon, sourceDecidesReader: false) == .rtl)
        #expect(ReadingMode.resolve(series: "auto", default: "rtl", source: .ltr) == .rtl, "Automatic follows Settings first")
        #expect(ReadingMode.resolve(series: nil, default: "rtl", source: .ltr) == .rtl)
        #expect(ReadingMode.resolve(series: "vertical", default: "auto", source: .rtl) == .continuous)
    }

    @Test("An opened vertical reader routes touches to its real scrolling surface")
    func openedVerticalTouchRouting() async throws {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = saved
        values["General.incognitoMode"] = true
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let chapter = HonbakoKit.Chapter(key: "touch")
        let reader = ReaderViewController(source: nil,
            manga: .init(sourceKey: "sumi-input-test", key: "touch", title: "Touch", viewer: .webtoon),
            chapter: chapter, startPage: 1)
        reader.honbakoIsPreparingOpening = true
        let container = HonbakoDirectReaderController(content: UIViewController())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = container
        window.isHidden = false
        container.show(reader)
        defer { reader.honbakoIsPreparingOpening = true; window.isHidden = true; window.rootViewController = nil }
        let scroll = try #require(reader.reader as? StripViewController)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
        }
        scroll.pageList.givesPages = { selected in
            (0..<8).map { .init(sourceId: "sumi-input-test", chapterId: selected.id, index: $0, image: image) }
        }
        scroll.open(chapter, at: 1)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !scroll.honbakoReadyForOpening, ContinuousClock.now < deadline {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(scroll.honbakoReadyForOpening)
        reader.honbakoDidOpenPreparedBook()
        window.layoutIfNeeded()
        #expect(scroll.scrollView.isScrollEnabled)
        #expect(scroll.scrollView.panGestureRecognizer.isEnabled)
        var hit = reader.view.hitTest(CGPoint(x: reader.view.bounds.width * 0.45,
                                             y: reader.view.bounds.height * 0.8), with: nil)
        var reachesScrollView = false
        var hitPath: [String] = []
        while let candidate = hit {
            hitPath.append(String(describing: type(of: candidate)))
            if candidate === scroll.scrollView { reachesScrollView = true }
            hit = candidate.superview
        }
        #expect(reachesScrollView, "Touch path must include native scrolling surface: \(hitPath)")
        scroll.go(toPage: 3)
        #expect(reader.view.accessibilityValue == "Chapter, page 3")
    }

    @Test("Reader keyboard commands expose reading actions and yield to a presented sheet")
    func keyboardCommandsYieldToSheets() async throws {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = saved
        values["General.incognitoMode"] = true
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let reader = ReaderViewController(source: nil,
            manga: .init(sourceKey: "sumi-input-test", key: "keyboard", title: "Keyboard"),
            chapter: .init(key: "first"), startPage: 1)
        reader.honbakoIsPreparingOpening = true
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = reader
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        #expect(reader.keyCommands == nil)
        reader.honbakoIsPreparingOpening = false
        let commands = try #require(reader.keyCommands)
        #expect(commands.contains { $0.input == UIKeyCommand.inputLeftArrow })
        #expect(commands.contains { $0.input == UIKeyCommand.inputRightArrow })
        #expect(commands.contains { $0.input == UIKeyCommand.inputDownArrow })
        #expect(commands.contains { $0.input == UIKeyCommand.inputUpArrow })
        #expect(commands.contains { $0.input == " " && $0.modifierFlags.isEmpty })
        #expect(commands.contains { $0.input == " " && $0.modifierFlags == .shift })
        #expect(commands.contains { $0.input == "l" && $0.modifierFlags == .command })
        #expect(commands.contains { $0.input == "w" && $0.modifierFlags == .command })
        #expect(commands.contains { $0.input == UIKeyCommand.inputEscape })
        #expect(!commands.contains { $0.action == #selector(ReaderViewController.shiftSpread) })
        #expect(!commands.contains { ($0.action.map(NSStringFromSelector) ?? "").localizedCaseInsensitiveContains("settings") })
        #expect(commands.allSatisfy { !$0.wantsPriorityOverSystemBehavior })
        let sheet = UIViewController()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            reader.present(sheet, animated: false) { continuation.resume() }
        }
        #expect(reader.presentedViewController === sheet)
        #expect(reader.keyCommands == nil)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            reader.dismiss(animated: false) { continuation.resume() }
        }
        #expect(reader.keyCommands?.count == commands.count)
        reader.honbakoIsPreparingOpening = true
    }
}
