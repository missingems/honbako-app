import SwiftUI

enum HonbakoSubscriptionPlan: String, CaseIterable, Identifiable {
    case monthly, annual, lifetime
    var id: String { rawValue }
    var title: String {
        switch self {
        case .monthly: "Monthly"
        case .annual: "Annual"
        case .lifetime: "Lifetime"
        }
    }

    var proName: LocalizedStringKey {
        switch self {
        case .monthly: "Pro per month"
        case .annual: "Pro per year"
        case .lifetime: "Pro lifetime"
        }
    }
}
