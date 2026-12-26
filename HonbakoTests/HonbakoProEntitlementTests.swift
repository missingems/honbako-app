@testable import Honbako
import Foundation
import Testing

struct HonbakoProEntitlementTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let product = "com.missingems.honbaku.pro"

    @Test("Only a recent verified, unexpired monthly subscription claim grants cached access")
    func verifiedClaims() {
        func claim(id: String? = nil, expires: Date? = .distantFuture, revoked: Date? = nil, verified: Date? = nil) -> HonbakoProEntitlement {
            .init(productID: id ?? product, expirationDate: expires, revocationDate: revoked, verifiedAt: verified ?? now)
        }
        #expect(!claim(expires: nil).isActive(at: now, productID: product), "Perpetual or incomplete claims do not grant monthly Pro")
        #expect(claim(expires: now.addingTimeInterval(60)).isActive(at: now, productID: product))
        #expect(claim(expires: now.addingTimeInterval(60), verified: now.addingTimeInterval(-31 * 86_400)).isActive(at: now, productID: product), "A 31-day monthly period is not cut off by a 30-day cache limit")
        #expect(!claim(id: "another.product").isActive(at: now, productID: product))
        #expect(!claim(expires: now).isActive(at: now, productID: product))
        #expect(!claim(revoked: now.addingTimeInterval(-1)).isActive(at: now, productID: product))
        #expect(!claim(verified: now.addingTimeInterval(-33 * 86_400)).isActive(at: now, productID: product))
        #expect(!claim(verified: now.addingTimeInterval(1)).isActive(at: now, productID: product))
    }

    @Test("Only the lifetime product is active without an expiry date")
    func lifetimeClaims() {
        let lifetime = HonbakoProStore.lifetimeProductID
        func claim(id: String, expires: Date? = nil, revoked: Date? = nil, verified: Date? = nil) -> HonbakoProEntitlement {
            .init(productID: id, expirationDate: expires, revocationDate: revoked, verifiedAt: verified ?? now)
        }
        #expect(HonbakoProStore.productIDs.contains(lifetime))
        #expect(!HonbakoProStore.subscriptionProductIDs.contains(lifetime))
        #expect(claim(id: lifetime).isActive(at: now, productID: lifetime))
        #expect(claim(id: lifetime).isLifetime)
        #expect(!claim(id: lifetime, revoked: now.addingTimeInterval(-1)).isActive(at: now, productID: lifetime))
        #expect(!claim(id: lifetime).isActive(at: now, productID: product), "A lifetime claim is not a monthly one")
        for subscription in HonbakoProStore.subscriptionProductIDs {
            #expect(!claim(id: subscription).isActive(at: now, productID: subscription), "A subscription with no expiry grants nothing")
        }
        #expect(claim(id: lifetime, expires: now.addingTimeInterval(86_400)).isActive(at: now, productID: lifetime))
        #expect(!claim(id: lifetime, expires: now.addingTimeInterval(-1)).isActive(at: now, productID: lifetime))
        #expect(!claim(id: lifetime, verified: now.addingTimeInterval(-33 * 86_400)).isActive(at: now, productID: lifetime))
        #expect(HonbakoProAccessPolicy.hasPro(personalFeaturesEnabled: false, verifiedEntitlement: claim(id: lifetime), at: now, productID: lifetime))
        #expect(HonbakoProStore.widgetAccessExpiration(for: claim(id: lifetime), at: now) == .distantFuture)
        #expect(HonbakoProStore.widgetAccessExpiration(for: claim(id: lifetime, revoked: now), at: now) == nil)
        #expect(HonbakoSubscriptionManagementView.plan(of: claim(id: lifetime)) == .lifetime)
        #expect(HonbakoSubscriptionManagementView.plan(of: claim(id: HonbakoProStore.annualProductID)) == .annual)
        #expect(HonbakoSubscriptionManagementView.plan(of: claim(id: product)) == .monthly)
    }
}
