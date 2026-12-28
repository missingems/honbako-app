import SwiftUI

enum HonbakoSubscriptionPlan {
    case monthly, annual, lifetime

    var proName: LocalizedStringKey {
        switch self {
        case .monthly: "Pro per month"
        case .annual: "Pro per year"
        case .lifetime: "Pro lifetime"
        }
    }
}
