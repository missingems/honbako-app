import Foundation
import StoreKit

struct HonbakoRemoteAccessProof: Equatable, Sendable {
    let endpoint: URL
    var appTransaction: String?
    var purchase: HonbakoRemotePurchase?

    init?(appTransaction: String?, appEndpoint: URL?, purchase: HonbakoRemotePurchase?) {
        guard let endpoint = appEndpoint ?? purchase?.endpoint else { return nil }
        self.endpoint = endpoint
        self.appTransaction = appEndpoint == nil ? nil : appTransaction
        self.purchase = purchase?.endpoint == endpoint ? purchase : nil
        guard self.appTransaction != nil || self.purchase != nil else { return nil }
    }

    @MainActor
    static func current(asking: Bool = false) async -> Self? {
        var result = try? await AppTransaction.shared
        if asking {
            if case .verified? = result {} else { result = (try? await AppTransaction.refresh()) ?? result }
        }
        var endpoint: URL?
        if case .verified(let app)? = result { endpoint = HonbakoRemoteMCP.endpoint(forVerifiedEnvironment: app.environment) }
        return Self(appTransaction: result?.jwsRepresentation, appEndpoint: endpoint,
                    purchase: await HonbakoProStore.shared.remotePurchase())
    }
}

struct HonbakoRemotePurchase: Equatable, Sendable {
    let signedTransaction: String
    let endpoint: URL
    let isLifetime: Bool
    var lifetimeTransaction: String?

    init(signedTransaction: String, endpoint: URL, isLifetime: Bool, lifetimeTransaction: String? = nil) {
        self.signedTransaction = signedTransaction
        self.endpoint = endpoint
        self.isLifetime = isLifetime
        self.lifetimeTransaction = lifetimeTransaction
    }

    init?(verification: VerificationResult<Transaction>, at date: Date = .now) {
        guard case .verified(let transaction) = verification,
              HonbakoProStore.grantsPro(transaction, at: date),
              let endpoint = HonbakoRemoteMCP.endpoint(forVerifiedEnvironment: transaction.environment) else { return nil }
        signedTransaction = verification.jwsRepresentation
        self.endpoint = endpoint
        isLifetime = transaction.productID == HonbakoProStore.lifetimeProductID
    }

    static func choose(subscription: Self?, lifetime: Self?) -> Self? {
        guard var purchase = subscription else { return lifetime }
        if let lifetime, lifetime.isLifetime, !purchase.isLifetime, lifetime.endpoint == purchase.endpoint {
            purchase.lifetimeTransaction = lifetime.signedTransaction
        }
        return purchase
    }
}
