import StoreKit
import SwiftUI

struct HonbakoPaywallView: View {
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacyURL = URL(string: "https://honbako.xyz/privacy/")!

    let feature: HonbakoProFeature?
    let restored: (String?) -> Void
    let unlocked: () -> Void
    @ObservedObject private var store = HonbakoProStore.shared
    @State private var processing = false
    @State private var lastRestoreResult: String?
    @State private var shown: HonbakoShowcaseSheet.Selection?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isBusy: Bool { processing || store.isLoading }
    private var largeText: Bool { typeSize >= .xxLarge }

    var body: some View {
        GeometryReader { proxy in
            if verticalSizeClass == .compact, proxy.size.width >= 560, !largeText {
                HStack(spacing: 0) {
                    features(includesFinePrint: false)
                    ScrollView {
                        purchase(includesFinePrint: true)
                            .padding(.vertical, 12)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: min(380, proxy.size.width * 0.46))
                }
            } else {
                features(includesFinePrint: largeText)
                    .honbakoSafeAreaBar(edge: .bottom) {
                        purchase(includesFinePrint: !largeText)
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

    private func features(includesFinePrint: Bool) -> some View {
        let items = HonbakoProCatalog.items()
        return ScrollView {
            VStack(spacing: 14) {
                ForEach(HonbakoProCatalog.groups(leading: feature)) { group in
                    HonbakoShowcaseCard(items: group.entries.compactMap { entry in items.first { $0.id == entry.id } }) { item in
                        shown = .init(items: items, selected: item.id)
                    }
                }
                if includesFinePrint { finePrint }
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

    private func purchase(includesFinePrint: Bool) -> some View {
        VStack(spacing: 10) {
            if let lifetime = store.lifetimeProduct {
                Button(action: buy) {
                    ZStack {
                        Text("Buy Once for \(lifetime.displayPrice)").font(.headline).opacity(processing ? 0 : 1)
                        if processing { ProgressView().tint(.white) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(HonbakoPalette.action)
                .foregroundStyle(HonbakoPalette.onAction)
                .controlSize(.large)
                .disabled(isBusy)
                .accessibilityIdentifier("Honbako.Plan.Continue")
            } else {
                unavailable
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
        processing = true
        Task {
            defer { processing = false }
            await store.purchase()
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
