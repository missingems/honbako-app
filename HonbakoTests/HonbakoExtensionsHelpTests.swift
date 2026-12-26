@testable import Honbako
import SwiftUI
import Testing
import UIKit

struct HonbakoExtensionsHelpTests {
    private static let runtimes: [HonbakoExtensionsHelp.Runtime] = [.device, .personalServer]

    @Test("Help never names another app, a third party's repository, or the old server name")
    func copyStaysNeutral() {
        for runtime in Self.runtimes {
            let words = HonbakoExtensionsHelp.items(runtime: runtime).flatMap(\.words).joined(separator: " ")
            for banned in ["Aidoku", "Keiyoushi", "Mihon", "Tachiyomi", "Suwayomi", "Discord", "!"] {
                #expect(!words.contains(banned), "\(runtime) help names \(banned)")
            }
            for pointer in ["search the web", "Find Repository", "github"] {
                #expect(!words.localizedCaseInsensitiveContains(pointer))
            }
        }
    }

    @Test("Each build answers only what applies to it")
    func questionsFollowTheBuild() {
        let ids = { (runtime: HonbakoExtensionsHelp.Runtime) in HonbakoExtensionsHelp.items(runtime: runtime).map(\.id) }
        #expect(ids(.device) == ["what", "add", "where", "adult", "terms", "maintainers", "icloud"])
        #expect(ids(.personalServer) == ["what", "add", "where", "maintainers"])

        let places = { (runtime: HonbakoExtensionsHelp.Runtime) in
            HonbakoExtensionsHelp.items(runtime: runtime).first { $0.id == "where" }?.places.map(\.symbol) ?? []
        }
        #expect(places(.device) == ["iphone", "externaldrive"])
        #expect(places(.personalServer) == ["externaldrive"])
    }

    @Test("Adding a repository warns that Honbako recommends none, and 18+ warns the mark can be wrong")
    func warningsAreSetApart() throws {
        let items = HonbakoExtensionsHelp.items(runtime: .device)
        let add = try #require(items.first { $0.id == "add" })
        #expect(add.callouts.contains { $0.kind == .warning && $0.text.contains("doesn’t include or recommend") })
        let adult = try #require(items.first { $0.id == "adult" })
        #expect(adult.callouts.contains { $0.kind == .warning && $0.symbol == "exclamationmark.triangle" })
        for item in items {
            #expect(!item.answer.isEmpty || !item.places.isEmpty)
            for sentence in item.words { #expect(sentence.count < 200, "Keep \(item.id) short") }
        }
    }

    @Test("A repository row shows the host and path without the scheme")
    func shortLink() {
        #expect(HonbakoSourceListsView.shortLink("https://example.com/extensions/index.min.json") == "example.com/extensions/index.min.json")
        #expect(HonbakoSourceListsView.shortLink("not a link") == "not a link")
    }
}

@MainActor
struct HonbakoExtensionsHelpRenderTests {
    private func render<Content: View>(_ view: Content, as name: String) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "Rendering needs the hosted app's visible scene")
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: NavigationStack { view })
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<6 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
        }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        #expect(image.size == window.bounds.size)
        if let directory = ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    @Test("Help renders with questions open, for each build")
    func help() async throws {
        try await render(HonbakoExtensionsHelpView(runtime: .device, initiallyExpanded: ["add", "adult", "where"]), as: "extensions-help-device")
        try await render(HonbakoExtensionsHelpView(runtime: .personalServer, initiallyExpanded: ["where"]), as: "extensions-help-personal")
    }

    #if HONBAKO_JAVA_EXTENSIONS
    @Test("Repositories render a fixture repository with its link")
    func repositories() async throws {
        let fixture = JavaExtensionRepositories.Repository(indexURL: URL(string: "https://example.com/extensions/index.min.json")!,
                                                           name: "Example Repository")
        try await render(HonbakoSourceListsView(runtime: .device, fixedDeviceRepositories: [fixture]), as: "repositories-device")
    }
    #endif

    #if HONBAKO_EXTERNAL_SOURCES
    @Test("Extensions renders its repositories, the 18+ setting and Help")
    func extensions() async throws {
        try await render(HonbakoExtensionsView(runtime: .device), as: "extensions-device")
    }
    #endif
}
