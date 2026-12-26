@testable import Honbako
import HonbakoKit
import SwiftUI
import UIKit
import Vision
import XCTest

@MainActor
final class HonbakoReaderSheetsDuoTests: XCTestCase {
    func testReaderSheetsInARealReader() async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = original
        values["General.incognitoMode"] = true
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }

        let manga = try HonbakoSampleBooks.manga(0)
        let chapters = try XCTUnwrap(manga.chapters)
        let english = try XCTUnwrap(chapters.first { $0.language == "en" })
        let display = ProcessInfo.processInfo.environment["HONBAKO_DUO_DISPLAY"] ?? "phone"

        let reader = ReaderViewController(source: HonbakoSampleBooks.source, manga: manga, chapter: english, startPage: 1)
        reader.honbakoIsPreparingOpening = true
        let container = HonbakoDirectReaderController(content: reader)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        await settle(window, steps: 20)
        reader.honbakoDidOpenPreparedBook()
        reader.showBars()
        await settle(window, steps: 40)

        reader.openReaderSettings()
        await settle(window, steps: 50)
        XCTAssertNotNil(reader.presentedViewController, "Reader Settings must open")
        try await keep(window, name: "duo-\(display)-reader-settings")
        let settingsText = try recognizedText(window)
        let twoPages = window.bounds.width > window.bounds.height
        XCTAssertEqual(settingsText.contains("panelbypanel"), !twoPages, settingsText)
        XCTAssertTrue(settingsText.contains("thisbook") || settingsText.contains("thisseries"), settingsText)
        XCTAssertTrue(settingsText.contains("readingmode"), settingsText)
        if let list = firstScrollView(in: try XCTUnwrap(reader.presentedViewController?.view)) {
            list.setContentOffset(CGPoint(x: 0, y: min(110, max(0, list.contentSize.height - list.bounds.height
                + list.adjustedContentInset.bottom))), animated: false)
            await settle(window, steps: 20)
        }
        try await keep(window, name: "duo-\(display)-reader-settings-scrolled")
        let lowerText = try recognizedText(window)
        XCTAssertTrue((settingsText + lowerText).contains("language"), settingsText + lowerText)
        if HonbakoDeviceModel.isPhoneDuo {
            XCTAssertTrue((settingsText + lowerText).contains("covermode"),
                          "Cover Mode belongs in Reader Settings on a Duo: \(lowerText)")
        }

        if let list = firstScrollView(in: try XCTUnwrap(reader.presentedViewController?.view)) {
            list.setContentOffset(CGPoint(x: 0, y: list.contentSize.height - list.bounds.height
                + list.adjustedContentInset.bottom), animated: false)
            await settle(window, steps: 20)
        }
        try await keep(window, name: "duo-\(display)-reader-settings-end")
        let labels = accessibilityLabels(in: try XCTUnwrap(reader.presentedViewController?.view))
        XCTAssertEqual(labels.contains { $0.hasPrefix(NSLocalizedString("reader.pagePairs", comment: "")) }, twoPages, "\(labels)")

        let context = reader.seriesSettingsContext()
        let model = HonbakoReaderSeriesModel(context: context)
        XCTAssertEqual(model.languages.count, HonbakoSampleBooks.languages.count)
        model.selectedLanguage = "ja"
        for _ in 0..<100 where reader.chapter.key != "ja-book-0" {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(reader.chapter.key, "ja-book-0", "Picking Japanese continues in the Japanese edition")
        await settle(window, steps: 40)
        XCTAssertNil(reader.presentedViewController, "Reader Settings closes once the language is switched")

        reader.openReaderSettings()
        await settle(window, steps: 40)
        reader.seriesSettingsContext().showChapters("fr")
        for _ in 0..<60 {
            if let host = reader.presentedViewController, !(host is UINavigationController),
               String(describing: type(of: host)).contains("Chapters") { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        await settle(window, steps: 40)
        let presented = try XCTUnwrap(reader.presentedViewController, "Show Chapters must open the chapter list")
        XCTAssertTrue(String(describing: type(of: presented)).contains("HonbakoReaderChaptersView"),
                      "Show Chapters opens Chapters, found \(type(of: presented))")
        try await keep(window, name: "duo-\(display)-chapters")
        presented.dismiss(animated: false)
        await settle(window, steps: 10)

        reader.openChapterList()
        await settle(window, steps: 50)
        XCTAssertNotNil(reader.presentedViewController)
        try await keep(window, name: "duo-\(display)-chapters-list")
        reader.presentedViewController?.dismiss(animated: false)
        await settle(window, steps: 10)
        reader.honbakoIsPreparingOpening = true
    }

    private func keep(_ window: UIWindow, name: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["HONBAKO_SHOTS"] else { return }
        let marker = URL(fileURLWithPath: folder).appendingPathComponent("\(name).ready")
        try Data().write(to: marker)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        for child in view.subviews { if let found = firstScrollView(in: child) { return found } }
        return nil
    }

    private func accessibilityLabels(in view: UIView) -> [String] {
        ([view.accessibilityLabel].compactMap { $0 }) + ((view.accessibilityElements ?? []).compactMap { ($0 as? NSObject)?.accessibilityLabel })
            + view.subviews.flatMap { accessibilityLabels(in: $0) }
    }

    private func recognizedText(_ window: UIWindow) throws -> String {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: XCTUnwrap(image.cgImage)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ").lowercased().replacingOccurrences(of: " ", with: "")
    }

    private func settle(_ window: UIWindow, steps: Int) async {
        for _ in 0..<steps {
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
}
