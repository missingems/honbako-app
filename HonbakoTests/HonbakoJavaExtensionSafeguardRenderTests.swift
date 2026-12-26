@testable import Honbako
import SwiftUI
import Testing
import UIKit

@MainActor
struct HonbakoJavaExtensionSafeguardRenderTests {
    private static var repository: JavaExtensionRepositories.Repository {
        .init(indexURL: URL(string: "https://honbako.xyz/sample/index.min.json")!, name: "Honbako Sample")
    }

    private static func offer(_ name: String, package: String, warning: Int64) -> JavaExtensionRepositories.Offer {
        .init(package: .init(name: name, packageName: package, extensionLib: "1.4", versionCode: 1, versionName: "1.4.1",
                             language: "en", contentWarning: warning, iconURL: nil,
                             artifacts: [.init(format: .javaArchive, url: URL(string: "https://honbako.xyz/sample/jar/sample.jar")!)],
                             sources: []), repository: repository)
    }

    private func window(_ controller: UIViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "Rendering needs the hosted app's visible scene")
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = controller
        window.isHidden = false
        return window
    }

    private func settle(_ window: UIWindow, for duration: Duration = .milliseconds(600)) async throws {
        for _ in 0..<6 {
            window.layoutIfNeeded()
            try await Task.sleep(for: duration / 6)
        }
    }

    private func save(_ window: UIWindow, as name: String) throws {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        #expect(image.size == window.bounds.size)
        if let directory = ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    @Test("The terms for extensions on this device render")
    func deviceTerms() async throws {
        let window = try window(UIHostingController(rootView: HonbakoExtensionTermsView {}))
        defer { window.isHidden = true; window.rootViewController = nil }
        try await settle(window)
        try save(window, as: "terms-on-device")
    }

    @Test("The reinstall question renders with the extension and repository named")
    func reinstallPrompt() async throws {
        let root = UIViewController()
        root.view.backgroundColor = .systemBackground
        let window = try window(root)
        defer { window.isHidden = true; window.rootViewController = nil }
        try await settle(window, for: .milliseconds(200))
        let alert = JavaExtensionReinstallPrompt.alert(for: Self.offer("Honbako Sample", package: "xyz.honbako.sample", warning: 1)) { _ in }
        #expect(alert.actions.map(\.title) == ["Install", "Show Repositories", "Cancel"].map { String(localized: String.LocalizationValue($0)) })
        #expect(alert.title?.contains("Honbako Sample") == true)
        #expect(alert.message?.contains("honbako.xyz") == true)
        root.present(alert, animated: false)
        try await settle(window)
        try save(window, as: "reinstall-prompt")
        alert.dismiss(animated: false)
        try await settle(window, for: .milliseconds(200))
    }

    @Test("18+ extensions are hidden until the setting is confirmed")
    func adultSetting() async throws {
        UserDefaults.standard.removeObject(forKey: JavaExtensionPolicy.showsAdultKey)
        defer { UserDefaults.standard.removeObject(forKey: JavaExtensionPolicy.showsAdultKey) }
        let offers = [Self.offer("Honbako Sample", package: "xyz.honbako.sample", warning: 1),
                      Self.offer("Honbako Sample After Dark", package: "xyz.honbako.sampleadult", warning: 3)]
        let host = UIHostingController(rootView: NavigationStack {
            HonbakoExtensionsView(runtime: .device, device: .init(fixed: [Self.repository: offers]))
        })
        let window = try window(host)
        defer { window.isHidden = true; window.rootViewController = nil }
        try await settle(window, for: .milliseconds(900))
        try save(window, as: "adult-setting-off")

        func switches(in view: UIView) -> [UISwitch] {
            (view as? UISwitch).map { [$0] } ?? view.subviews.flatMap(switches)
        }
        if let toggle = switches(in: window).first {
            toggle.setOn(true, animated: false)
            toggle.sendActions(for: .valueChanged)
            try await settle(window, for: .milliseconds(900))
            #expect(!JavaExtensionPolicy.showsAdult())
            try save(window, as: "adult-setting-confirm")
            host.presentedViewController?.dismiss(animated: false)
            try await settle(window, for: .milliseconds(200))
        }

        UserDefaults.standard.set(true, forKey: JavaExtensionPolicy.showsAdultKey)
        try await settle(window, for: .milliseconds(600))
        try save(window, as: "adult-setting-on")
    }

    @Test("A search that only finds hidden 18+ extensions offers the setting", arguments: [false, true])
    func searchingForAHiddenExtension(showsAdult: Bool) async throws {
        UserDefaults.standard.set(showsAdult, forKey: JavaExtensionPolicy.showsAdultKey)
        defer { UserDefaults.standard.removeObject(forKey: JavaExtensionPolicy.showsAdultKey) }
        let offers = [Self.offer("Honbako Sample", package: "xyz.honbako.sample", warning: 1),
                      Self.offer("After Dark", package: "xyz.honbako.sampleadult", warning: 2)]
        func switches(in view: UIView) -> [UISwitch] {
            (view as? UISwitch).map { [$0] } ?? view.subviews.flatMap(switches)
        }
        for (query, offered) in [("dark", !showsAdult), ("sample", false), ("nowhere", false)] {
            let window = try window(UIHostingController(rootView: NavigationStack {
                HonbakoExtensionsView(runtime: .device, query: query, device: .init(fixed: [Self.repository: offers]))
            }))
            defer { window.isHidden = true; window.rootViewController = nil }
            try await settle(window, for: .milliseconds(900))
            #expect(switches(in: window).isEmpty == !offered, "\(query)")
            try save(window, as: "adult-search-\(query)-\(showsAdult)")
        }
    }
}
