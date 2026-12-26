#if targetEnvironment(simulator)
@testable import Honbako
import Foundation
import StoreKit
import StoreKitTest
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.arguments.contains("--honbako-storekit-tests")
    && !(ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"] ?? "").isEmpty,
    "Needs the HonbakoStoreKitTests scheme and a folder for the renders."))
struct HonbakoPaywallRenderTests {
    private final class BundleMarker: NSObject {}

    private static let phone = CGSize(width: 402, height: 874)
    private static let duoOuter = CGSize(width: 466, height: 678)

    @Test("The paywall, its pages, the subscription screen and What's New render at every size")
    func renders() async throws {
        let bundled = try #require(Bundle(for: BundleMarker.self).url(forResource: "HonbakoPro", withExtension: "storekit"))
        let groupID = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
        var fixture = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: bundled)) as? [String: Any])
        var groups = try #require(fixture["subscriptionGroups"] as? [[String: Any]])
        groups[0]["id"] = groupID
        var subscriptions = try #require(groups[0]["subscriptions"] as? [[String: Any]])
        for index in subscriptions.indices { subscriptions[index]["subscriptionGroupID"] = groupID }
        groups[0]["subscriptions"] = subscriptions
        fixture["subscriptionGroups"] = groups
        fixture["identifier"] = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("HonbakoPaywall-\(UUID().uuidString).storekit")
        try JSONSerialization.data(withJSONObject: fixture).write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let store = HonbakoProStore.shared
        defer {
            session.clearTransactions()
            Task { @MainActor in await store.refreshEntitlement(); await store.loadProduct() }
        }
        await store.refreshEntitlement()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        repeat {
            await store.loadProduct()
            if store.lifetimeProduct != nil, store.introductoryTrials.count == 2 { break }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        try #require(store.product != nil && store.annualProduct != nil && store.lifetimeProduct != nil)
        try #require(store.introductoryTrials.count == 2, "A new subscription group must offer both trials")

        try await render(HonbakoProView(feature: nil), size: Self.phone, name: "01-paywall-trial-light")
        try await render(HonbakoProView(feature: nil), size: Self.phone, dark: true, name: "02-paywall-trial-dark")
        try await render(HonbakoProView(feature: nil, initialPlan: .lifetime), size: Self.phone, name: "03-paywall-lifetime-selected")
        try await render(HonbakoProView(feature: .japaneseGuide, initialPlan: .monthly), size: Self.phone, dark: true,
                         name: "04-paywall-from-locked-feature-monthly-dark")
        try await render(HonbakoProView(feature: nil).environment(\.dynamicTypeSize, .accessibility3),
                         size: Self.phone, name: "05-paywall-accessibility3")
        try await render(HonbakoProView(feature: nil).environment(\.dynamicTypeSize, .xxxLarge),
                         size: Self.phone, name: "06-paywall-xxxlarge")
        try await render(HonbakoProView(feature: nil), size: Self.duoOuter, name: "20-duo-outer-paywall")
        try await render(HonbakoProView(feature: nil).environment(\.verticalSizeClass, .compact),
                         size: CGSize(width: 594, height: 466), name: "21-duo-outer-landscape-paywall")
        try await render(HonbakoProView(feature: nil).environment(\.horizontalSizeClass, .regular),
                         size: CGSize(width: 475, height: 669), dark: true, name: "22-duo-inner-half-paywall-dark")
        try await render(HonbakoProView(feature: nil).environment(\.horizontalSizeClass, .regular),
                         size: CGSize(width: 704, height: 880), name: "30-ipad-sheet-paywall")

        let pro = HonbakoProCatalog.items()
        for (index, id) in ["japaneseGuide", "cloudProgress"].enumerated() where pro.contains(where: { $0.id == id }) {
            try await render(HonbakoShowcaseSheet(title: "Honbako Pro", selection: .init(items: pro, selected: id)),
                             size: Self.phone, dark: index == 1, name: "1\(index)-showcase-\(id)")
        }
        try await render(HonbakoShowcaseSheet(title: "Honbako Pro", selection: .init(items: pro, selected: "offline")),
                         size: Self.duoOuter, name: "23-duo-outer-showcase")
        try await render(HonbakoShowcaseSheet(title: "Honbako Pro", selection: .init(items: pro, selected: "offline")),
                         size: CGSize(width: 594, height: 466), name: "24-duo-outer-landscape-showcase")
        let entry = try #require(HonbakoChangelog.all(deviceExtensions: true).first)
        try await render(HonbakoWhatsNewSheet(entry: entry), size: Self.phone, name: "14-whats-new-after-update")
        try await render(HonbakoWhatsNewSheet(entry: entry), size: Self.duoOuter, dark: true, name: "25-duo-outer-whats-new-dark")
        try await render(NavigationStack { HonbakoWhatsNewListView(changelog: [entry]) }.tint(HonbakoPalette.accent),
                         size: Self.phone, name: "15-settings-whats-new-list")

        let subscription = try await session.buyProduct(identifier: HonbakoProStore.productID)
        await subscription.finish()
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if store.hasVerifiedPro { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(store.hasVerifiedPro && store.hasActiveSubscription)
        try await render(HonbakoProView(feature: nil), size: Self.phone, name: "12-subscriber-management")

        try session.expireSubscription(productIdentifier: HonbakoProStore.productID)
        try await AppStore.sync()
        for _ in 0..<100 {
            await store.refreshEntitlement()
            await store.loadProduct()
            if !store.hasPro, store.introductoryTrials.isEmpty, store.annualProduct != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(!store.hasPro)
        #expect(store.introductoryTrials.isEmpty, "A used trial must not be offered again")
        try await render(HonbakoProView(feature: nil), size: Self.phone, name: "07-paywall-no-trial-light")
        try await render(HonbakoProView(feature: nil), size: Self.phone, dark: true, name: "08-paywall-no-trial-dark")
    }

    private func render<Content: View>(_ content: Content, size: CGSize, dark: Bool = false, name: String) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let host = UIHostingController(rootView: content.environment(\.colorScheme, dark ? .dark : .light))
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<25 {
            window.layoutIfNeeded(); host.view.setNeedsLayout(); host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        #expect(image.size == size)
        let directory = try #require(ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"])
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try #require(image.pngData()).write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}
#endif
