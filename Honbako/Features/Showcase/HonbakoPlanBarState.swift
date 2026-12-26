import Foundation
import StoreKit

struct HonbakoPlanOffer: Equatable, Identifiable {
    let plan: HonbakoSubscriptionPlan
    let displayPrice: String
    let price: Decimal
    let currencyCode: String?
    var trial: HonbakoSubscriptionTrial?

    var id: String { plan.rawValue }
}

struct HonbakoPlanBarState: Equatable {
    let offers: [HonbakoPlanOffer]
    let selected: HonbakoSubscriptionPlan

    init(offers: [HonbakoPlanOffer], selected: HonbakoSubscriptionPlan) {
        let order: [HonbakoSubscriptionPlan] = [.monthly, .annual, .lifetime]
        self.offers = order.compactMap { plan in offers.first { $0.plan == plan } }
        self.selected = selected
    }

    @MainActor
    init(store: HonbakoProStore, selected: HonbakoSubscriptionPlan) {
        self.init(offers: [HonbakoSubscriptionPlan.lifetime].compactMap { plan in
            store.product(for: plan).map { product in
                HonbakoPlanOffer(plan: plan, displayPrice: product.displayPrice, price: product.price,
                                 currencyCode: product.priceFormatStyle.currencyCode,
                                 trial: plan == .lifetime ? nil : store.introductoryTrials[product.id])
            }
        }, selected: selected)
    }

    static func preferredPlan(_ wanted: HonbakoSubscriptionPlan = .lifetime,
                              among offers: [HonbakoPlanOffer]) -> HonbakoSubscriptionPlan {
        let available = offers.map(\.plan)
        if available.contains(wanted) { return wanted }
        return [.lifetime, .annual, .monthly].first(where: available.contains) ?? wanted
    }

    var selectedOffer: HonbakoPlanOffer? { offers.first { $0.plan == selected } }

    var yearlySaving: Int? {
        guard let monthly = offers.first(where: { $0.plan == .monthly }),
              let annual = offers.first(where: { $0.plan == .annual }),
              monthly.currencyCode == annual.currencyCode else { return nil }
        return HonbakoSubscriptionPricing.saving(monthly: monthly.price, annual: annual.price)
    }

    func priceLine(for offer: HonbakoPlanOffer) -> String {
        switch offer.plan {
        case .monthly: String(localized: "\(offer.displayPrice) per month")
        case .annual: String(localized: "\(offer.displayPrice) per year")
        case .lifetime: String(localized: "\(offer.displayPrice) once")
        }
    }

    var buttonTitle: String {
        guard let offer = selectedOffer else { return String(localized: "Continue") }
        if offer.plan == .lifetime { return String(localized: "Buy Once for \(offer.displayPrice)") }
        return offer.trial == nil ? String(localized: "Subscribe") : String(localized: "Try Free")
    }

    var billedLine: String? {
        guard let offer = selectedOffer else { return nil }
        let price = offer.displayPrice
        switch offer.plan {
        case .lifetime: return nil
        case .monthly:
            if let trial = offer.trial {
                return String(localized: "\(trial.durationDescription) free, then \(price) per month · Auto-renews")
            }
            return String(localized: "\(price) per month · Auto-renews")
        case .annual:
            if let trial = offer.trial {
                return String(localized: "\(trial.durationDescription) free, then \(price) per year · Auto-renews")
            }
            return String(localized: "\(price) per year · Auto-renews")
        }
    }

    var termsLine: String? {
        guard let offer = selectedOffer else { return nil }
        return offer.plan == .lifetime ? nil : String(localized: "Auto-renews until canceled in App Store subscriptions.")
    }

    func accessibilityLabel(for offer: HonbakoPlanOffer) -> String {
        var parts = [Self.name(of: offer.plan), priceLine(for: offer)]
        if let trial = offer.trial { parts.append(trial.title) }
        if offer.plan == .annual, let yearlySaving { parts.append(String(localized: "Save \(yearlySaving)%")) }
        return parts.joined(separator: ", ")
    }

    static func name(of plan: HonbakoSubscriptionPlan) -> String {
        switch plan {
        case .monthly: String(localized: "Monthly")
        case .annual: String(localized: "Yearly")
        case .lifetime: String(localized: "Lifetime")
        }
    }
}
