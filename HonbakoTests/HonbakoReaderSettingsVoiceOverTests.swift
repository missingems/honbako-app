@testable import Honbako
import HonbakoKit
import UIKit
import XCTest

@MainActor
final class HonbakoReaderSettingsVoiceOverTests: XCTestCase {
    func testOnlyTheSettingsAreReadUntilTheyClose() async throws {
        let (window, library, reader) = try await openBook()
        defer { window.isHidden = true; window.rootViewController = nil }
        let container = try XCTUnwrap(reader.navigationController?.presentationController?.containerView)

        for _ in 0..<2 {
            reader.openReaderSettings()
            await settle(window)
            let settings = try XCTUnwrap(reader.presentedViewController, "Reader Settings must open")
            let isSheet = settings.activePresentationController is UISheetPresentationController
            XCTAssertEqual(isSheet, UIDevice.current.userInterfaceIdiom == .phone)
            XCTAssertEqual(container.accessibilityViewIsModal, !isSheet, "The book must not keep VoiceOver from the sheet")
            XCTAssertEqual(container.accessibilityElementsHidden, isSheet, "Close Book lies under the sheet and must not be pressed there")
            XCTAssertEqual(library.view.accessibilityElementsHidden, isSheet, "The library stays hidden behind the book")

            reader.dismiss(animated: true)
            for _ in 0..<5 where reader.presentedViewController != nil { await settle(window) }
            XCTAssertNil(reader.presentedViewController)
            XCTAssertTrue(container.accessibilityViewIsModal, "The book has VoiceOver to itself again")
            XCTAssertFalse(container.accessibilityElementsHidden, "The book can be read again")
            XCTAssertFalse(library.view.accessibilityElementsHidden)
        }
    }

    func testLibraryComesBackWhenTheBookClosesUnderTheSettings() async throws {
        let (window, library, reader) = try await openBook()
        defer { window.isHidden = true; window.rootViewController = nil }
        reader.openReaderSettings()
        await settle(window)
        XCTAssertNotNil(reader.presentedViewController)

        library.dismiss(animated: false)
        await settle(window)
        XCTAssertNil(library.presentedViewController)
        XCTAssertFalse(library.view.accessibilityElementsHidden, "A closed book must never leave the library hidden")
    }

    private func openBook() async throws -> (UIWindow, UIViewController, ReaderViewController) {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = original
        values["General.incognitoMode"] = true
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        addTeardownBlock { @MainActor in defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }

        let manga = try HonbakoSampleBooks.manga(0)
        let chapter = try XCTUnwrap(manga.chapters?.first { $0.language == "en" })
        let reader = ReaderViewController(source: HonbakoSampleBooks.source, manga: manga, chapter: chapter, startPage: 1)
        reader.honbakoIsPreparingOpening = true
        let book = HonbakoDirectReaderController(content: reader)
        book.modalPresentationStyle = .overFullScreen
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let library = UIViewController()
        window.rootViewController = library
        window.makeKeyAndVisible()
        library.present(book, animated: false)
        await settle(window)
        reader.honbakoDidOpenPreparedBook()
        reader.showBars()
        await settle(window)
        return (window, library, reader)
    }

    private func settle(_ window: UIWindow) async {
        for _ in 0..<40 {
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
}
