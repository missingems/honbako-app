@testable import Honbako
import HonbakoKit
import SwiftUI
import UIKit
import XCTest

@MainActor
final class HonbakoReaderSheetsDesignTests: XCTestCase {
    private static let manga = HonbakoKit.Manga(sourceKey: HonbakoSampleBooks.sourceKey,
        key: "book-0", title: HonbakoSampleBooks.titles[0], viewer: .rightToLeft)
    private static let chapters = HonbakoSampleBooks.chapters(0)

    private static var series: HonbakoReaderSeriesContext {
        HonbakoReaderSeriesContext(manga: manga, chapters: chapters, currentKey: "en-book-0",
            source: HonbakoSampleBooks.source, japaneseLearningEnabled: false, canRead: { _ in true },
            switchLanguage: { _, _, _ in })
    }

    func testReaderSheetsRenderOverThePage() async throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let suffix = style == .dark ? "dark" : "light"
            try await render(style: style, name: "reader-settings-\(suffix)") {
                UIHostingController(rootView: ReaderSettingsView(mangaId: Self.manga.identifier, reader: .paged,
                                                                 series: Self.series))
            }
            try await render(style: style, name: "reader-settings-scrolled-\(suffix)", scroll: true) {
                UIHostingController(rootView: ReaderSettingsView(mangaId: Self.manga.identifier, reader: .paged,
                                                                 series: Self.series))
            }
            try await render(style: style, name: "chapters-\(suffix)", detents: [.large()]) {
                UIHostingController(rootView: HonbakoReaderChaptersView(chapters: Self.chapters,
                    currentKey: "en-book-0", currentPage: 2, currentTotalPages: 6,
                    source: HonbakoSampleBooks.source, manga: Self.manga,
                    canRead: { _ in true }, select: { _, _ in }, close: {}))
            }
        }
    }

    func testSecondarySheetRendersOverThePage() async throws {
        let info = try XCTUnwrap(HonbakoSearchLanguageInfo(chapterLanguages: ["en", "ja", "fr", "zh-Hans"],
                                                           sourceLanguages: []))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await render(style: style, name: "chapter-languages-\(style == .dark ? "dark" : "light")") {
                UIHostingController(rootView: HonbakoSearchLanguageDetailsView(info: info))
            }
        }
    }

    func testTextReaderSettingsAndPopoversRender() async throws {
        let book = HonbakoReaderSeriesContext(manga: Self.manga, chapters: Self.chapters, currentKey: "en-book-0",
            source: HonbakoSampleBooks.source, japaneseLearningEnabled: nil, canRead: { _ in true },
            switchLanguage: { _, _, _ in })
        for style in [UIUserInterfaceStyle.light, .dark] {
            let suffix = style == .dark ? "dark" : "light"
            try await render(style: style, name: "text-reader-settings-\(suffix)") {
                UIHostingController(rootView: ReaderSettingsView(mangaId: Self.manga.identifier, reader: .text,
                                                                 series: book))
            }
            try await render(style: style, name: "chapters-popover-\(suffix)", popover: true) {
                let host = UIHostingController(rootView: HonbakoReaderChaptersView(chapters: Self.chapters,
                    currentKey: "en-book-0", currentPage: 2, currentTotalPages: 6,
                    source: HonbakoSampleBooks.source, manga: Self.manga,
                    canRead: { _ in true }, select: { _, _ in }, close: {}))
                host.preferredContentSize = CGSize(width: 340, height: 520)
                return host
            }
            try await render(style: style, name: "chapters-beside-series-\(suffix)", popover: true) {
                var manga = Self.manga
                manga.authors = ["Honbako"]
                manga.description = String(repeating: "A shelf that is never quite full, and the people who come to fill it. ", count: 6)
                let host = UIHostingController(rootView: HonbakoReaderChaptersView(chapters: Self.chapters,
                    currentKey: "en-book-0", currentPage: 2, currentTotalPages: 6,
                    source: HonbakoSampleBooks.source, manga: manga,
                    series: HonbakoReaderSeriesContext(manga: manga, chapters: Self.chapters, currentKey: "en-book-0",
                        source: HonbakoSampleBooks.source, japaneseLearningEnabled: nil, canRead: { _ in true },
                        switchLanguage: { _, _, _ in }),
                    canRead: { _ in true }, select: { _, _ in }, close: {}))
                host.preferredContentSize = CGSize(width: 720, height: 520)
                return host
            }
            try await render(style: style, name: "contents-popover-\(suffix)", popover: true) {
                let list = HonbakoReaderContentsViewController(entries: [
                    .init(title: "The Empty Shelf", page: 0), .init(title: "A Key", page: 4),
                    .init(title: "The Door", page: 9), .init(title: "Morning", page: 15)
                ], current: 1) { _ in }
                let panel = UINavigationController(rootViewController: list)
                panel.preferredContentSize = CGSize(width: 340, height: 420)
                return panel
            }
        }
    }

    private func render(style: UIUserInterfaceStyle, name: String, scroll: Bool = false, popover: Bool = false,
                        detents: [UISheetPresentationController.Detent] = [.medium(), .large()],
                        sheet makeSheet: () -> UIViewController) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: popover ? 820 : 402, height: 874)
        window.overrideUserInterfaceStyle = style
        if popover { window.traitOverrides.horizontalSizeClass = .regular }
        let root = UIViewController()
        root.view.backgroundColor = .white
        let page = UIImageView(frame: root.view.bounds)
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        page.contentMode = .scaleAspectFit
        if let url = try HonbakoSampleBooks.pages(book: 0).first?.address {
            page.image = UIImage(contentsOfFile: url.path)
        }
        root.view.addSubview(page)
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        await settle(window, steps: 10)

        let sheet = makeSheet()
        sheet.overrideUserInterfaceStyle = style
        if popover {
            sheet.modalPresentationStyle = .popover
            sheet.popoverPresentationController?.sourceView = root.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: 760, y: 800, width: 44, height: 44)
        } else if let controller = sheet.sheetPresentationController {
            controller.detents = detents
            controller.largestUndimmedDetentIdentifier = .medium
            controller.prefersGrabberVisible = true
        }
        root.present(sheet, animated: false)
        await settle(window, steps: 40)
        if scroll, let list = firstScrollView(in: sheet.view) {
            list.setContentOffset(CGPoint(x: 0, y: min(list.contentSize.height - list.bounds.height
                + list.adjustedContentInset.bottom, 330)), animated: false)
            await settle(window, steps: 20)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["HONBAKO_SHOTS"], let data = image.pngData() {
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            let marker = URL(fileURLWithPath: folder).appendingPathComponent("\(name).ready")
            try Data().write(to: marker)
            for _ in 0..<60 where FileManager.default.fileExists(atPath: marker.path) {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        sheet.dismiss(animated: false)
        await settle(window, steps: 5)
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        for child in view.subviews { if let found = firstScrollView(in: child) { return found } }
        return nil
    }

    private func settle(_ window: UIWindow, steps: Int) async {
        for _ in 0..<steps {
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
}
