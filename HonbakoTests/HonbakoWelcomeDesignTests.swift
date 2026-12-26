@testable import Honbako
import SwiftUI
import StoreKitTest
import UIKit
import Vision
import XCTest

@MainActor
final class HonbakoWelcomeDesignTests: XCTestCase {
    private enum Page { case welcome, plans }

    func testCompactRegularAndAccessibleWelcomePresentations() async throws {
        let session: SKTestSession?
        if ProcessInfo.processInfo.arguments.contains("--honbako-storekit-tests") {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "HonbakoPro", withExtension: "storekit"))
            session = try SKTestSession(contentsOf: url)
            session?.resetToDefaultState()
            session?.disableDialogs = true
            session?.clearTransactions()
            await HonbakoProStore.shared.refreshEntitlement()
            await HonbakoProStore.shared.loadProduct()
        } else { session = nil }
        defer { session?.clearTransactions() }
        for (name, size, scheme, type, sizeClass) in [
            ("closed-light", CGSize(width: 420, height: 760), ColorScheme.light, DynamicTypeSize.large, UserInterfaceSizeClass.compact),
            ("closed-dark", CGSize(width: 420, height: 760), ColorScheme.dark, DynamicTypeSize.large, UserInterfaceSizeClass.compact),
            ("open-dark", CGSize(width: 1000, height: 740), ColorScheme.dark, DynamicTypeSize.large, UserInterfaceSizeClass.regular),
            ("accessible-dark", CGSize(width: 420, height: 900), ColorScheme.dark, DynamicTypeSize.accessibility3, UserInterfaceSizeClass.compact)
        ] {
            let content = HonbakoWelcomeView(onFinish: {})
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, type)
                .environment(\.horizontalSizeClass, sizeClass)
            try await capture(name, size: size, dark: scheme == .dark, page: .welcome, content: content)
        }
        for (name, size, sizeClass) in [
            ("plans-iphone-dark", CGSize(width: 390, height: 844), UserInterfaceSizeClass.compact),
            ("plans-dark", CGSize(width: 1000, height: 740), UserInterfaceSizeClass.regular)
        ] {
            let content = HonbakoProView(feature: nil)
                .environment(\.colorScheme, .dark)
                .environment(\.horizontalSizeClass, sizeClass)
            try await capture(name, size: size, dark: true, page: .plans, content: content)
        }
        if session != nil {
            XCTAssertNotNil(HonbakoProStore.shared.annualProduct)
            XCTAssertEqual(HonbakoProStore.shared.introductoryTrials[HonbakoProStore.productID]?.periodUnit, .week)
            XCTAssertEqual(HonbakoProStore.shared.introductoryTrials[HonbakoProStore.annualProductID]?.periodUnit, .month)
            let paid = HonbakoProView(feature: .offline)
                .environment(\.colorScheme, .dark)
            try await capture("plans-annual-disclosure", size: CGSize(width: 390, height: 844), dark: true,
                              page: .plans, requiresRenewalPrice: true, content: paid)
        }
    }

    func testSubscribersSeeManagementAndFreeUsersSeeOffers() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "HonbakoPro", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let store = HonbakoProStore.shared
        await store.refreshEntitlement()
        await store.loadProduct()
        defer {
            session.clearTransactions()
            Task { await store.refreshEntitlement() }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let host = UIHostingController(rootView: HonbakoProView(feature: nil).environment(\.colorScheme, .dark))
        host.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        try await renderFrames(window: window, host: host)
        let free = try snapshot(host.view, expectedSize: window.bounds.size)
        let freeText = try recognizedText(free)
        XCTAssertTrue(freeText.contains("remotemcpserver") && freeText.contains("restorepurchases"), "Free members should see what Pro offers: \(freeText)")
        attach(free, name: "pro-free-offering")
        let transaction = try await session.buyProduct(identifier: HonbakoProStore.productID)
        await transaction.finish()
        try session.disableAutoRenewForTransaction(identifier: UInt(transaction.id))
        await store.refreshEntitlement()
        XCTAssertTrue(store.hasVerifiedPro)
        try await renderFrames(window: window, host: host)
        let member = try snapshot(host.view, expectedSize: window.bounds.size)
        let memberText = try recognizedText(member)
        XCTAssertTrue(memberText.contains("proisactive") && memberText.contains("managesubscription"))
        XCTAssertFalse(memberText.contains("remotemcpserver") || memberText.contains("subscribe") || memberText.contains("restorepurchases"),
                       "Existing members get management, with no plan picker or purchase CTA")
        attach(member, name: "pro-member-management")
        let count = session.allTransactions().count
        await store.purchase(plan: .annual)
        XCTAssertEqual(session.allTransactions().count, count, "An active subscriber cannot accidentally buy again")
        try session.refundTransaction(identifier: UInt(transaction.id))
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if !store.hasPro { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(store.hasPro)
        try await renderFrames(window: window, host: host)
        let returned = try snapshot(host.view, expectedSize: window.bounds.size)
        XCTAssertTrue(try recognizedText(returned).contains("restorepurchases"), "A refunded member can see the Pro offering again")
    }

    func testSettingsPaperInLightAndDark() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        for dark in [false, true] {
            let content = HonbakoSourcesView().environment(\.colorScheme, dark ? .dark : .light)
            let host = UIHostingController(rootView: content)
            host.overrideUserInterfaceStyle = dark ? .dark : .light
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.rootViewController = host
            window.isHidden = false
            try await renderFrames(window: window, host: host)
            let image = try snapshot(host.view, expectedSize: window.bounds.size)
            attach(image, name: dark ? "settings-paper-dark" : "settings-paper-light")
            let text = try recognizedText(image)
            XCTAssertTrue(text.contains("settings") && text.contains("searchsources") && text.contains("personalserver"),
                          "Settings controls must remain readable on paper: \(text)")
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func capture<Content: View>(_ name: String, size: CGSize, dark: Bool,
                                        page: Page, requiresRenewalPrice: Bool = false, content: Content) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "Native welcome snapshots require the foreground test-host scene")
        let host = UIHostingController(rootView: content)
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        try await renderFrames(window: window, host: host)
        let image = try snapshot(host.view, expectedSize: size)
        attach(image, name: name)

        let text = try recognizedText(image)
        if requiresRenewalPrice {
            XCTAssertTrue(text.contains("autorenews") && text.contains("year") && text.contains("monthfree") && text.contains("then"),
                          "The eligible annual trial and subsequent full annual renewal must be visible beside Continue before scrolling: \(text)")
        }
        if page == .welcome {
            XCTAssertTrue(text.contains("welcometohonbako"), "Missing visible welcome title in \(name): \(text)")
            XCTAssertTrue(text.contains("continue") && !text.contains("pro"),
                          "Continue must stay on screen, with nothing sold beside it in \(name): \(text)")
            XCTAssertTrue(text.contains("files"), "The first feature must render inside the viewport in \(name): \(text)")
        } else {
            XCTAssertTrue(text.contains("honbakopro") && text.contains("offlinereading"),
                "The paywall must list what Pro adds: \(text)")
            XCTAssertTrue(text.contains("restorepurchases"), "Restore Purchases must be visible without scrolling: \(text)")
        }
    }

    private func renderFrames<Content: View>(window: UIWindow, host: UIHostingController<Content>) async throws {
        for _ in 0..<8 {
            window.layoutIfNeeded()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func snapshot(_ view: UIView, expectedSize: CGSize) throws -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = expectedSize.width == 390 ? 3 : 2
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
        }
        XCTAssertEqual(image.size, expectedSize)
        return image
    }

    private func recognizedText(_ image: UIImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        let cgImage = try XCTUnwrap(image.cgImage)
        try VNImageRequestHandler(cgImage: cgImage).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined().lowercased().filter(\.isLetter)
    }

    private func attach(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = "welcome-\(name).png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
