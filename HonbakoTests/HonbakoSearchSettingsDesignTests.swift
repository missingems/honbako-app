@testable import Honbako
import SwiftUI
import UIKit
import XCTest

@MainActor
final class HonbakoSearchSettingsDesignTests: XCTestCase {
    func testGlassSearchAndSystemSettingsInBothAppearances() async throws {
        let books = try HonbakoSampleBooks.all().map {
            HonbakoBook(manga: $0, isInLibrary: true)
        }
        await HonbakoCoverArtworkLoader.shared.prepare(books)
        for dark in [false, true] {
            let search = HonbakoSearchPresentation()
            search.reveal()
            search.suspendKeyboard()
            let store = HonbakoLibraryStore(searchSourceLoader: { [] },
                snapshotLoader: { HonbakoLibrarySnapshot(saved: books, recent: []) })
            let main = HonbakoMainView(store: store, opening: HonbakoGridOpeningState(),
                search: search, insertion: HonbakoLibraryInsertionState(),
                openBook: { _, _ in })
            try await capture("glass-search-\(dark ? "dark" : "light")", dark: dark, content: main)
            try await capture("system-settings-\(dark ? "dark" : "light")", dark: dark,
                content: NavigationStack { HonbakoPersonalServerView() })
        }
    }

    private func capture<Content: View>(_ name: String, dark: Bool, content: Content) async throws {
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 900)
        let host = UIHostingController(rootView: content.environment(\.colorScheme, dark ? .dark : .light))
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(frame: bounds)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<8 {
            window.layoutIfNeeded()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
            XCTAssertTrue(host.view.drawHierarchy(in: bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
