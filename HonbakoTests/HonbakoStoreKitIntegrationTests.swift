#if targetEnvironment(simulator)
@testable import Honbako
import Foundation
import StoreKit
import StoreKitTest
import Testing

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.arguments.contains("--honbako-storekit-tests"),
    "Runs under the HonbakoStoreKitTests scheme, which starts the local StoreKit session before the app's store."))
struct HonbakoStoreKitIntegrationTests {
    private final class BundleMarker: NSObject {}

    @Test("A monthly or annual subscription bought before still unlocks Pro, isn't offered, and a refund removes it", arguments: [false, true])
    func verifiedSubscription(annual: Bool) async throws {
        try #require(ProcessInfo.processInfo.arguments.contains("--honbako-storekit-tests"),
            "Use the HonbakoStoreKitTests scheme to initialize the local StoreKit session before the app starts its store.")
        let expectedID = annual ? HonbakoProStore.annualProductID : HonbakoProStore.productID
        let bundle = Bundle(for: BundleMarker.self)
        let url = try #require(bundle.url(forResource: "HonbakoPro", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let store = HonbakoProStore.shared
        store.start()
        defer {
            session.clearTransactions()
            Task { @MainActor in await store.refreshEntitlement() }
        }
        await store.refreshEntitlement()
        #expect(!store.hasPro)
        #expect(!store.hasVerifiedPro)
        #expect(await store.remotePurchase() == nil)
        let catalogDeadline = ContinuousClock.now.advanced(by: .seconds(5))
        var sold: Product?
        repeat {
            await store.loadProduct()
            sold = try await Product.products(for: [expectedID]).first
            if sold != nil, store.lifetimeProduct != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < catalogDeadline
        let product = try #require(sold, "The local catalog has no \(expectedID); message: \(store.message ?? "none")")
        #expect(store.lifetimeProduct?.id == HonbakoProStore.lifetimeProductID, "Lifetime is the one thing Honbako sells")
        try #require(product.subscription?.subscriptionGroupID == "7AFB68E2",
            "Run this test with the HonbakoStoreKitTests scheme so StoreKit uses the local fixture before app launch.")
        #expect(product.type == .autoRenewable)
        #expect(product.subscription?.subscriptionPeriod.value == 1)
        #expect(product.subscription?.subscriptionPeriod.unit == (annual ? .year : .month))
        let transaction = try await session.buyProduct(identifier: expectedID)
        #expect(transaction.expirationDate != nil)
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if store.hasPro { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(store.hasPro, "The real verified StoreKit entitlement path is used, not a debug unlock")
        #expect(HonbakoProStore.cachedHasPro)
        #expect(store.hasVerifiedPro)
        #expect(HonbakoWelcomeGate.shouldPresent(completedVersion: 0, environment: [:]),
            "A restored subscription must not skip a new installation's introduction")
        #expect(!HonbakoWelcomeGate.shouldPresent(completedVersion: 2, environment: [:]),
            "An ordinary update must respect completed onboarding")
        #expect(await store.remotePurchase() == nil, "Xcode StoreKit test entitlements unlock local Pro, but cannot grant either remote environment")
        await transaction.finish()
        try session.refundTransaction(identifier: UInt(transaction.id))
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if !store.hasPro { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!store.hasPro)
        #expect(!HonbakoProStore.cachedHasPro)
        #expect(!store.hasVerifiedPro)
        #expect(await store.remotePurchase() == nil)
    }

    @Test("A lifetime purchase unlocks Pro with no expiry, a subscriber can still buy it, and a refund removes it")
    func lifetimePurchase() async throws {
        try #require(ProcessInfo.processInfo.arguments.contains("--honbako-storekit-tests"))
        let url = try #require(Bundle(for: BundleMarker.self).url(forResource: "HonbakoPro", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let store = HonbakoProStore.shared
        store.start()
        defer {
            session.clearTransactions()
            Task { @MainActor in await store.refreshEntitlement() }
        }
        await store.refreshEntitlement()
        #expect(!store.hasPro)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        repeat {
            await store.loadProduct()
            if store.lifetimeProduct != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        let product = try #require(store.lifetimeProduct, "The fixture must sell the lifetime product")
        #expect(product.type == .nonConsumable)
        #expect(product.subscription == nil)
        #expect(product.id == HonbakoProStore.lifetimeProductID)

        let subscription = try await session.buyProduct(identifier: HonbakoProStore.productID)
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if store.hasPro { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(store.hasPro)
        #expect(!store.ownsLifetime)
        #expect(store.hasActiveSubscription)

        let lifetime = try await session.buyProduct(identifier: HonbakoProStore.lifetimeProductID)
        #expect(lifetime.expirationDate == nil)
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if store.ownsLifetime { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(store.ownsLifetime, "Lifetime outranks the subscription beside it")
        #expect(store.hasActiveSubscription, "The subscription keeps running until the reader cancels it")
        #expect(store.hasVerifiedPro)
        #expect(store.activeEntitlement?.expirationDate == nil)
        #expect(store.widgetAccessExpiration == .distantFuture)
        #expect(HonbakoProStore.cachedHasPro)

        await subscription.finish()
        try session.refundTransaction(identifier: UInt(subscription.id))
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if !store.hasActiveSubscription { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!store.hasActiveSubscription)
        #expect(store.hasPro, "Lifetime alone keeps Pro")
        #expect(store.ownsLifetime)

        await lifetime.finish()
        try session.refundTransaction(identifier: UInt(lifetime.id))
        for _ in 0..<50 {
            await store.refreshEntitlement()
            if !store.hasPro { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!store.hasPro)
        #expect(!HonbakoProStore.cachedHasPro)
        #expect(store.widgetAccessExpiration == nil)
    }
}
#endif
