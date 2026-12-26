import SwiftUI

struct HonbakoProView: View {
    let feature: HonbakoProFeature?
    var initialPlan: HonbakoSubscriptionPlan = .lifetime
    @ObservedObject private var store = HonbakoProStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var restoreResult: String?
    @State private var showingRestoreResult = false

    private var showsOffer: Bool { !store.hasPro && store.hasCheckedEntitlement }

    var body: some View {
        NavigationStack {
            Group {
                if store.hasPro {
                    HonbakoSubscriptionManagementView()
                } else if !store.hasCheckedEntitlement {
                    ProgressView("Checking your purchases…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { HonbakoPaperBackground().ignoresSafeArea() }
                } else {
                    HonbakoPaywallView(feature: feature, initialPlan: initialPlan,
                                       restored: { result in
                                           restoreResult = result
                                           showingRestoreResult = result != nil
                                       }, unlocked: { dismiss() })
                }
            }
            .navigationTitle("Honbako Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                        .accessibilityIdentifier("Honbako.Plan.Close")
                }
                if showsOffer {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Link(destination: HonbakoPaywallView.termsURL) {
                            Label("Terms of Use", systemImage: "doc.text")
                        }
                        .accessibilityIdentifier("Honbako.Plan.Terms")
                        Link(destination: HonbakoPaywallView.privacyURL) {
                            Label("Privacy Policy", systemImage: "hand.raised")
                        }
                        .accessibilityIdentifier("Honbako.Plan.Privacy")
                    }
                }
            }
        }
        .tint(HonbakoPalette.accent)
        .alert("Restore Purchases", isPresented: $showingRestoreResult) {
            Button("general.ok", role: .cancel) {}
        } message: {
            Text(restoreResult ?? "")
        }
        .task(id: store.hasPro) {
            await store.refreshEntitlement()
            guard !store.hasPro else { return }
            await store.loadProduct()
        }
    }
}
