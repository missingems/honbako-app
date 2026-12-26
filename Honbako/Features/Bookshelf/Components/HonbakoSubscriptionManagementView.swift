import StoreKit
import SwiftUI

struct HonbakoSubscriptionManagementView: View {
    static func plan(of entitlement: HonbakoProEntitlement) -> HonbakoSubscriptionPlan {
        if entitlement.isLifetime { return .lifetime }
        return entitlement.productID == HonbakoProStore.annualProductID ? .annual : .monthly
    }

    var continueReading: (() -> Void)?
    @ObservedObject private var store = HonbakoProStore.shared
    @State private var managingSubscription = false
    @State private var buyingLifetime = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            Group {
                Section {
                    Label("Pro Is Active", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                        .accessibilityIdentifier("Honbako.Subscription.Active")
                    if store.hasVerifiedPro, let entitlement = store.activeEntitlement {
                        LabeledContent("Plan") { Text(Self.plan(of: entitlement).proName) }
                            .accessibilityIdentifier("Honbako.Subscription.Plan")
                        if let expiration = entitlement.expirationDate {
                            LabeledContent("Access Until") {
                                Text(expiration, format: .dateTime.day().month().year())
                            }
                        }
                    }
                } footer: {
                    if !store.hasVerifiedPro, !HonbakoProStore.personalFeaturesEnabled {
                        Text("Honbako granted this Pro access.")
                    }
                }
                if store.ownsLifetime {
                    if store.hasActiveSubscription {
                        Section {
                            Button("Manage Subscription") { managingSubscription = true }
                                .accessibilityIdentifier("Honbako.Subscription.Manage")
                        } footer: {
                            Text("You still have a Pro subscription. Lifetime doesn’t cancel it, so cancel it to avoid another charge.")
                                .accessibilityIdentifier("Honbako.Subscription.StillSubscribed")
                        }
                    }
                } else if store.hasVerifiedPro {
                    Section {
                        Button("Manage Subscription") { managingSubscription = true }
                            .accessibilityIdentifier("Honbako.Subscription.Manage")
                    } footer: {
                        Text("Change your plan or cancel in your Apple Account. Your Pro access continues until the end of your current period.")
                    }
                    if let lifetime = store.lifetimeProduct {
                        Section {
                            Button {
                                buyingLifetime = true
                                Task {
                                    defer { buyingLifetime = false }
                                    await store.purchase(plan: .lifetime)
                                }
                            } label: {
                                HStack {
                                    Text("Buy Lifetime for \(lifetime.displayPrice)")
                                    if buyingLifetime { Spacer(); ProgressView() }
                                }
                            }
                            .disabled(buyingLifetime || store.isLoading)
                            .accessibilityIdentifier("Honbako.Subscription.BuyLifetime")
                        } footer: {
                            Text("Pay once and keep Pro. Your subscription keeps renewing until you cancel it in your Apple Account.")
                        }
                        if let message = store.message {
                            Section { Text(message).foregroundStyle(.secondary) }
                        }
                    }
                }
                if let continueReading {
                    Section {
                        Button("Continue to Library", action: continueReading)
                            .accessibilityIdentifier("Honbako.Subscription.ContinueReading")
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .task { if store.lifetimeProduct == nil { await store.loadProduct() } }
        .manageSubscriptionsSheet(isPresented: $managingSubscription, subscriptionGroupID: "22521322")
        .onChange(of: managingSubscription) {
            if !managingSubscription { Task { await store.refreshEntitlement() } }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await store.refreshEntitlement() } }
        }
    }
}
