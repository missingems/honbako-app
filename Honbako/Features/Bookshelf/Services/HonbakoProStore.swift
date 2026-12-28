import Combine
import Foundation
import StoreKit

@MainActor
final class HonbakoProStore: ObservableObject {
    static let shared = HonbakoProStore()
    nonisolated static let productID = "com.missingems.honbaku.pro"
    nonisolated static let annualProductID = "com.missingems.honbaku.pro.annual"
    nonisolated static let lifetimeProductID = HonbakoProEntitlement.lifetimeProductID
    nonisolated static let subscriptionProductIDs: Set<String> = [productID, annualProductID]
    nonisolated static let productIDs: Set<String> = subscriptionProductIDs.union([lifetimeProductID])
    nonisolated static let entitlementChangedNotification = Notification.Name("Honbako.Pro.EntitlementChanged")
    nonisolated static let cacheKey = "Honbako.Pro.VerifiedEntitlement.v1"
    @Published private(set) var hasPro = cachedHasPro
    @Published private(set) var hasVerifiedPro = false
    @Published private(set) var hasCheckedEntitlement = false
    @Published private(set) var activeEntitlement: HonbakoProEntitlement? = cachedEntitlement
    @Published private(set) var lifetimeProduct: Product?
    @Published private(set) var hasActiveSubscription = false
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?
    private var listener: Task<Void, Never>?
    private var customerInfoListener: Task<Void, Never>?
    private var entitlementGeneration = 0

    nonisolated static var personalFeaturesEnabled: Bool {
        HonbakoProAccessPolicy.personalFeaturesEnabled(infoDictionary: Bundle.main.infoDictionary)
    }

    nonisolated private static var cachedEntitlement: HonbakoProEntitlement? {
        UserDefaults.standard.data(forKey: cacheKey).flatMap {
            try? JSONDecoder().decode(HonbakoProEntitlement.self, from: $0)
        }
    }

    nonisolated static var cachedHasPro: Bool {
        let claim = cachedEntitlement
        return HonbakoProAccessPolicy.hasPro(personalFeaturesEnabled: personalFeaturesEnabled,
            verifiedEntitlement: claim, at: .now, productID: claim.flatMap { productIDs.contains($0.productID) ? $0.productID : nil } ?? productID)
    }

    var widgetAccessExpiration: Date? {
        if Self.personalFeaturesEnabled { return .distantFuture }
        guard let data = UserDefaults.standard.data(forKey: Self.cacheKey),
              let claim = try? JSONDecoder().decode(HonbakoProEntitlement.self, from: data),
              Self.productIDs.contains(claim.productID) else { return nil }
        return Self.widgetAccessExpiration(for: claim, at: .now)
    }

    nonisolated static func widgetAccessExpiration(for claim: HonbakoProEntitlement, at now: Date) -> Date? {
        if claim.isLifetime, claim.expirationDate == nil {
            return claim.isActive(at: now, productID: claim.productID) ? .distantFuture : nil
        }
        guard let expiry = claim.expirationDate, HonbakoWidgetSnapshot.hasPro(expiresAt: expiry, at: now),
              claim.isActive(at: min(now, expiry.addingTimeInterval(-1)), productID: claim.productID) else { return nil }
        return expiry
    }

    nonisolated static func grantsPro(_ transaction: Transaction, at date: Date = .now) -> Bool {
        guard transaction.revocationDate == nil else { return false }
        if transaction.productID == lifetimeProductID { return transaction.productType == .nonConsumable }
        return subscriptionProductIDs.contains(transaction.productID) && transaction.productType == .autoRenewable
            && transaction.expirationDate.map { $0 > date } == true
    }

    var ownsLifetime: Bool { activeEntitlement?.isLifetime == true }

    func start() {
        guard listener == nil else { return }
        HonbakoRevenueCat.configure()
        let finishes = !HonbakoRevenueCat.isEnabled
        listener = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { return }
                if case .verified(let transaction) = result, Self.productIDs.contains(transaction.productID) {
                    await self?.refreshEntitlement()
                    if finishes { await transaction.finish() }
                }
            }
        }
        customerInfoListener = HonbakoRevenueCat.observeCustomerInfo { [weak self] in await self?.refreshEntitlement() }
        Task { await refreshEntitlement() }
    }

    func loadProduct() async {
        guard !Self.personalFeaturesEnabled, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            var found = await HonbakoRevenueCat.offeredLifetime()
            if found?.type != .nonConsumable {
                found = try await Product.products(for: [Self.lifetimeProductID]).first { $0.type == .nonConsumable }
            }
            lifetimeProduct = found
            message = found == nil ? String(localized: "Pro purchases aren’t available yet. Reading your library remains free.") : nil
        } catch {
            message = String(localized: "The App Store couldn’t be reached. Try again later.")
        }
    }

    func refreshEntitlement() async {
        entitlementGeneration += 1
        var generation = entitlementGeneration
        var verified: HonbakoProEntitlement?
        var active: HonbakoProEntitlement?
        var subscribed = false
        var passes = 0
        repeat {
            generation = entitlementGeneration
            passes += 1
            verified = nil
            subscribed = false
            for await result in Transaction.currentEntitlements {
                guard case .verified(let transaction) = result, Self.grantsPro(transaction) else { continue }
                let claim = HonbakoProEntitlement(productID: transaction.productID,
                    expirationDate: transaction.expirationDate, revocationDate: transaction.revocationDate, verifiedAt: .now)
                guard claim.isActive(at: .now, productID: transaction.productID) else { continue }
                if claim.isLifetime { verified = claim } else {
                    subscribed = true
                    if verified == nil { verified = claim }
                }
            }
            active = verified
            if active == nil {
                active = await HonbakoRevenueCat.entitlement(knownProducts: Self.productIDs, defaultProduct: Self.productID)
            }
        } while generation != entitlementGeneration && passes < 3
        if let active, let data = try? JSONEncoder().encode(active) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.cacheKey) }
        let enabled = HonbakoProAccessPolicy.hasPro(personalFeaturesEnabled: Self.personalFeaturesEnabled,
            verifiedEntitlement: active, at: .now, productID: active?.productID ?? Self.productID)
        NotificationCenter.default.post(name: .init("Honbako.Widgets.Entitlement"), object: nil)
        let remoteEnabled = verified != nil
        let changed = hasPro != enabled || hasVerifiedPro != remoteEnabled || ownsLifetime != (active?.isLifetime == true)
        activeEntitlement = active
        hasActiveSubscription = subscribed
        hasCheckedEntitlement = true
        hasVerifiedPro = remoteEnabled
        if changed {
            hasPro = enabled
            NotificationCenter.default.post(name: Self.entitlementChangedNotification, object: enabled)
        }
    }

    func remotePurchase() async -> HonbakoRemotePurchase? {
        var subscription: HonbakoRemotePurchase?, lifetime: HonbakoRemotePurchase?
        for await result in Transaction.currentEntitlements {
            guard let purchase = HonbakoRemotePurchase(verification: result) else { continue }
            if purchase.isLifetime { lifetime = lifetime ?? purchase } else { subscription = subscription ?? purchase }
        }
        return .choose(subscription: subscription, lifetime: lifetime)
    }

    func purchase() async {
        guard !Self.personalFeaturesEnabled, !isLoading, let product = lifetimeProduct else { return }
        isLoading = true
        defer { isLoading = false }
        await refreshEntitlement()
        guard !ownsLifetime else { return }
        if HonbakoRevenueCat.isEnabled {
            let outcome = await HonbakoRevenueCat.purchase(product)
            guard outcome != .cancelled else { return }
            await refreshEntitlement()
            if ownsLifetime { message = nil; return }
            switch outcome {
            case .purchased: message = String(localized: "This purchase couldn’t be verified. No Pro features were unlocked.")
            case .pending: message = String(localized: "Your purchase is awaiting approval.")
            case .failed(let reason): message = String(localized: "The purchase didn’t complete. \(reason)")
            case .cancelled: break
            }
            return
        }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result else {
                    message = String(localized: "This purchase couldn’t be verified. No Pro features were unlocked.")
                    return
                }
                await refreshEntitlement()
                await transaction.finish()
                message = nil
            case .pending: message = String(localized: "Your purchase is awaiting approval.")
            case .userCancelled: break
            @unknown default: message = String(localized: "The purchase didn’t complete. Try again later.")
            }
        } catch { message = String(localized: "The purchase didn’t complete. \(error.localizedDescription)") }
    }

    func restore() async {
        guard !Self.personalFeaturesEnabled, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        var restored = true
        if HonbakoRevenueCat.isEnabled {
            do { try await HonbakoRevenueCat.restore() }
            catch {
                do { try await AppStore.sync() } catch { restored = false }
            }
        } else {
            do { try await AppStore.sync() } catch { restored = false }
        }
        await refreshEntitlement()
        if hasPro { message = String(localized: "Pro purchases restored.") }
        else if restored { message = String(localized: "No active Pro purchase was found.") }
        else { message = String(localized: "Purchases couldn’t be restored. Try again later.") }
    }

    deinit {
        listener?.cancel()
        customerInfoListener?.cancel()
    }
}
