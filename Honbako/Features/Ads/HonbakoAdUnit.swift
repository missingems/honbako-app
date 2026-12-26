import Foundation
import StoreKit

enum HonbakoAdUnit {
    static let test = "ca-app-pub-3940256099942544/3986624511"

    static func current() async -> String? {
        #if DEBUG
        return test
        #else
        guard case .verified(let app)? = try? await AppTransaction.shared else { return nil }
        return unit(environment: app.environment, configured: Bundle.main.object(forInfoDictionaryKey: "HonbakoAdUnitID") as? String)
        #endif
    }

    static func unit(environment: AppStore.Environment, configured: String?) -> String? {
        guard environment == .production else { return test }
        guard let configured, configured.hasPrefix("ca-app-pub-"), configured != test else { return nil }
        return configured
    }
}
