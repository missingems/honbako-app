import StoreKit
import SwiftUI

struct HonbakoPaywallView: View {
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacyURL = URL(string: "https://honbako.xyz/privacy/")!

    let feature: HonbakoProFeature?
    let initialPlan: HonbakoSubscriptionPlan
    let restored: (String?) -> Void
    let unlocked: () -> Void
    @ObservedObject private var store = HonbakoProStore.shared
    @State private var chosenPlan: HonbakoSubscriptionPlan?
    @State private var processing = false
    @State private var lastRestoreResult: String?
    @State private var shown: HonbakoShowcaseSheet.Selection?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var state: HonbakoPlanBarState {
        let offers = HonbakoPlanBarState(store: store, selected: initialPlan).offers
        let wanted = chosenPlan.flatMap { plan in offers.contains { $0.plan == plan } ? plan : nil }
        return HonbakoPlanBarState(offers: offers,
                                   selected: wanted ?? HonbakoPlanBarState.preferredPlan(initialPlan, among: offers))
    }

    private var isBusy: Bool { processing || store.isLoading }
    private var plansScroll: Bool { typeSize >= HonbakoPlanPicker.stackedFrom }

    var body: some View {
        GeometryReader { proxy in
            if verticalSizeClass == .compact, proxy.size.width >= 560, !plansScroll {
                HStack(spacing: 0) {
                    features(includingPlans: false)
                    ScrollView {
                        purchase(includesPlans: true, includesFinePrint: true)
                            .padding(.vertical, 12)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: min(380, proxy.size.width * 0.46))
                }
            } else {
                features(includingPlans: plansScroll)
                    .honbakoSafeAreaBar(edge: .bottom) {
                        purchase(includesPlans: !plansScroll, includesFinePrint: !plansScroll)
                            .padding(.top, 10)
                            .padding(.bottom, 8)
                            .background { HonbakoPaperBackground().honbakoSoftFooterEdge().ignoresSafeArea(.container, edges: [.bottom, .horizontal]) }
                    }
            }
        }
        .background { HonbakoPaperBackground().ignoresSafeArea() }
        .sheet(item: $shown) { selection in
            HonbakoShowcaseSheet(title: "Honbako Pro", selection: selection)
        }
    }

    private func features(includingPlans: Bool) -> some View {
        let items = HonbakoProCatalog.items()
        return ScrollView {
            VStack(spacing: 14) {
                ForEach(HonbakoProCatalog.groups(leading: feature)) { group in
                    HonbakoShowcaseCard(items: group.entries.compactMap { entry in items.first { $0.id == entry.id } }) { item in
                        shown = .init(items: items, selected: item.id)
                    }
                }
                if includingPlans {
                    if state.offers.count > 1 { HonbakoPlanPicker(state: state, isDisabled: isBusy) { chosenPlan = $0 } }
                    finePrint
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .honbakoScrollsShowcaseRows()
    }

    private func purchase(includesPlans: Bool, includesFinePrint: Bool) -> some View {
        let state = state
        return VStack(spacing: 10) {
            if state.offers.isEmpty {
                unavailable
            } else {
                if includesPlans, state.offers.count > 1 {
                    HonbakoPlanPicker(state: state, isDisabled: isBusy) { chosenPlan = $0 }
                }
                if let billed = state.billedLine {
                    Text(billed)
                        .font(.subheadline.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("Honbako.Plan.RenewalPrice")
                }
                Button(action: buy) {
                    ZStack {
                        Text(state.buttonTitle).font(.headline).opacity(processing ? 0 : 1)
                        if processing { ProgressView().tint(.white) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(HonbakoPalette.action)
                .foregroundStyle(HonbakoPalette.onAction)
                .controlSize(.large)
                .disabled(isBusy || state.selectedOffer == nil)
                .accessibilityIdentifier("Honbako.Plan.Continue")
            }
            if includesFinePrint { finePrint }
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private var finePrint: some View {
        VStack(spacing: 2) {
            if let message = store.message, message != lastRestoreResult {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("Honbako.Plan.Message")
            } else if let terms = state.termsLine {
                Text(terms)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("Honbako.Plan.Terms.Renewal")
            }
            Button(action: restore) {
                Text("Restore Purchases")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(HonbakoPalette.accent)
            .disabled(isBusy)
            .accessibilityIdentifier("Honbako.Plan.Restore")
        }
    }

    @ViewBuilder
    private var unavailable: some View {
        if store.isLoading {
            ProgressView("Checking the App Store…")
                .frame(minHeight: 44)
        } else {
            Text("This plan isn’t available from the App Store yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again") { Task { await store.loadProduct() } }
                .frame(minHeight: 44)
                .accessibilityIdentifier("Honbako.Plan.TryAgain")
        }
    }

    private func buy() {
        let plan = state.selected
        processing = true
        Task {
            defer { processing = false }
            await store.purchase(plan: plan)
            if store.hasVerifiedPro { finishUnlock() }
        }
    }

    private func restore() {
        processing = true
        Task {
            defer { processing = false }
            await store.restore()
            if store.hasVerifiedPro { finishUnlock(); return }
            lastRestoreResult = store.message
            restored(store.message)
        }
    }

    private func finishUnlock() {
        let defaults = UserDefaults.standard
        let previous = defaults.integer(forKey: HonbakoWelcomeGate.completionKey)
        defaults.set(HonbakoWelcomeGate.completionVersion(from: previous),
                     forKey: HonbakoWelcomeGate.completionKey)
        if previous == 0 { HonbakoWhatsNewGate.markSeen(HonbakoChangelog.currentVersion, in: defaults) }
        if Choices.syncsWithICloud.value {
            CloudSyncStatus.shared.start()
            Task { await CloudSyncStatus.shared.refreshAccount() }
        }
        NotificationCenter.default.post(name: .shelfChanged, object: nil)
        unlocked()
    }
}
