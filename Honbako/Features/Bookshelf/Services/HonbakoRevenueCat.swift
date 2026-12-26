import Foundation
import RevenueCat
import StoreKit

@MainActor
enum HonbakoRevenueCat {
    static let entitlementID = "pro"
    nonisolated static let infoKey = "HonbakoRevenueCatAPIKey"
    nonisolated static let offeringsTimeout: Duration = .seconds(6)
    private static var offered: [String: Package] = [:]

    nonisolated static func apiKey(infoDictionary: [String: Any]?, environment: [String: String]) -> String? {
        guard environment["XCTestConfigurationFilePath"] == nil,
              let key = (infoDictionary?[infoKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              key.hasPrefix("appl_") else { return nil }
        return key
    }

    static var isEnabled: Bool { Purchases.isConfigured }

    static func configure() {
        guard !Purchases.isConfigured,
              let key = apiKey(infoDictionary: Bundle.main.infoDictionary, environment: ProcessInfo.processInfo.environment) else { return }
        Purchases.logLevel = .warn
        Purchases.configure(with: Configuration.Builder(withAPIKey: key)
            .with(storeKitVersion: .storeKit2)
            .with(entitlementVerificationMode: .informational)
            .build())
    }

    static func observeCustomerInfo(_ refresh: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard isEnabled else { return nil }
        return Task {
            for await _ in Purchases.shared.customerInfoStream {
                guard !Task.isCancelled else { return }
                await refresh()
            }
        }
    }

    static func offeredProducts() async -> [Product]? {
        guard isEnabled else { return nil }
        let offering = await withTaskGroup(of: Offering?.self) { group in
            group.addTask { try? await Purchases.shared.offerings().current }
            group.addTask { try? await Task.sleep(for: offeringsTimeout); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let offering else { return nil }
        let usable = [offering.monthly, offering.annual, offering.lifetime].compactMap { $0 }.filter { $0.storeProduct.sk2Product != nil }
        guard !usable.isEmpty else { return nil }
        offered = Dictionary(usable.map { ($0.storeProduct.productIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        return usable.compactMap(\.storeProduct.sk2Product)
    }

    enum PurchaseOutcome: Equatable {
        case purchased
        case cancelled
        case pending
        case failed(String)
    }

    static func purchase(_ product: Product) async -> PurchaseOutcome {
        do {
            let result: PurchaseResultData
            if let package = offered[product.id] {
                result = try await Purchases.shared.purchase(package: package)
            } else {
                result = try await Purchases.shared.purchase(product: StoreProduct(sk2Product: product))
            }
            return result.userCancelled ? .cancelled : .purchased
        } catch let error as ErrorCode {
            switch error {
            case .purchaseCancelledError: return .cancelled
            case .paymentPendingError: return .pending
            default: return .failed(error.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func restore() async throws {
        _ = try await Purchases.shared.restorePurchases()
    }

    nonisolated static func counts(isSandbox: Bool, storeIsProduction: Bool) -> Bool {
        !(isSandbox && storeIsProduction)
    }

    private static var knownStoreIsProduction: Bool?

    private static func storeIsProduction() async -> Bool {
        if let knownStoreIsProduction { return knownStoreIsProduction }
        var production = false
        if case .verified(let app)? = try? await AppTransaction.shared { production = app.environment == .production }
        knownStoreIsProduction = production
        return production
    }

    static func entitlement(knownProducts: Set<String>, defaultProduct: String, at now: Date = .now) async -> HonbakoProEntitlement? {
        guard isEnabled, let info = try? await Purchases.shared.customerInfo(fetchPolicy: .fromCacheOnly),
              info.entitlements.verification == .verified,
              let pro = info.entitlements[entitlementID], pro.isActive else { return nil }
        guard await counts(isSandbox: pro.isSandbox, storeIsProduction: storeIsProduction()) else { return nil }
        let productID = knownProducts.contains(pro.productIdentifier) ? pro.productIdentifier : defaultProduct
        return HonbakoProEntitlement(productID: productID,
                                     expirationDate: pro.expirationDate ?? now.addingTimeInterval(86_400),
                                     revocationDate: nil, verifiedAt: now)
    }
}
