@testable import Honbako
import Foundation
import SwiftUI
import Testing
import UIKit

@MainActor
struct HonbakoMCPPermissionTests {
    private typealias Service = HonbakoAutomationService
    private static let keys = ["LibraryAccess", "PageAccess", "LibraryChanges", "SourceChanges", "Annotations"]
    private static let sharing = "Honbako.Automation.ShareReading"

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "HonbakoMCPPermissionTests-\(UUID().uuidString)")! }
    private func allowed(_ defaults: UserDefaults) -> [String] { Self.keys.filter { Service.allows($0, in: defaults) } }

    @Test("Someone new shares only the library until they choose")
    func startsSmall() {
        let defaults = defaults()
        Service.keepEarlierChoices(in: defaults)
        #expect(allowed(defaults) == ["LibraryAccess"])
        #expect(!defaults.bool(forKey: Self.sharing))
    }

    @Test("Someone already connected keeps what they had", arguments: ["Honbako.Automation.Enabled", "Honbako.LocalMCP.Enabled", sharing])
    func connectedKeepTheirs(_ sign: String) {
        let defaults = defaults()
        defaults.set(true, forKey: sign)
        defaults.set(false, forKey: "Honbako.MCP.PageAccess")
        Service.keepEarlierChoices(in: defaults)
        #expect(allowed(defaults) == Self.keys.filter { $0 != "PageAccess" })
    }

    @Test("Changing one switch before connecting doesn't turn the others on at the next launch")
    func lookedAtOnce() {
        let defaults = defaults()
        Service.keepEarlierChoices(in: defaults)
        defaults.set(true, forKey: "Honbako.MCP.PageAccess")
        Service.keepEarlierChoices(in: defaults)
        #expect(allowed(defaults) == ["LibraryAccess", "PageAccess"])
    }

    @Test("Everything chosen in the sheet is kept, off as well as on")
    func choicesAreKept() {
        let defaults = defaults()
        Service.store(["libraryRead": false, "readingRead": true, "pageRead": true, "libraryWrite": false,
                       "sourcesWrite": false, "annotationsWrite": true], in: defaults)
        #expect(allowed(defaults) == ["PageAccess", "Annotations"])
        #expect(defaults.bool(forKey: Self.sharing))
        for key in Self.keys { #expect(defaults.object(forKey: "Honbako.MCP." + key) != nil) }
    }

    @Test("The sheet renders in both kinds of connection")
    func sheetRenders() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for remote in [true, false] {
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: HonbakoAIConsentView(remote: remote, choices: ["libraryRead": true]) { _ in })
            window.isHidden = false
            defer { window.isHidden = true; window.rootViewController = nil }
            for _ in 0..<4 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(100)) }
            #expect(window.rootViewController?.view.bounds.size == window.bounds.size)
        }
    }
}
