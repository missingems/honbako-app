import Foundation

struct HonbakoProEntitlement: Codable, Equatable, Sendable {
    let productID: String
    let expirationDate: Date?
    let revocationDate: Date?
    let verifiedAt: Date

    static let lifetimeProductID = "com.missingems.honbaku.pro.lifetime"

    var isLifetime: Bool { productID == Self.lifetimeProductID }

    func isActive(at date: Date, productID expected: String) -> Bool {
        productID == expected && revocationDate == nil
            && (expirationDate.map { $0 > date } ?? isLifetime)
            && verifiedAt <= date && date.timeIntervalSince(verifiedAt) < 32 * 86_400
    }
}
