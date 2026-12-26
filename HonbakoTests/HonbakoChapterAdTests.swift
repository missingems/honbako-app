@testable import Honbako
import Foundation
import HonbakoKit
import StoreKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoChapterAdTests {
    @Test("Every third chapter end carries an ad, and never two within a few minutes")
    func pacing() {
        var pacing = HonbakoAdPacing()
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(!pacing.isDue(at: start), "A new reader's first chapter ends as it always has")
        pacing.chapterEnded()
        #expect(!pacing.isDue(at: start))
        pacing.chapterEnded()
        #expect(pacing.isDue(at: start))
        pacing.showedAd(at: start)
        pacing.chapterEnded()
        pacing.chapterEnded()
        #expect(!pacing.isDue(at: start.addingTimeInterval(60)), "Three short chapters in a minute don't earn another")
        #expect(pacing.isDue(at: start.addingTimeInterval(HonbakoAdPacing.shortestGap)))
        #expect(pacing.isDue(at: start.addingTimeInterval(-86_400)), "A clock set back doesn't hold ads off for good")
    }

    @Test("Pacing is remembered between launches")
    func remembered() throws {
        let name = "HonbakoChapterAdTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var pacing = HonbakoAdPacing.load(from: defaults)
        #expect(pacing == HonbakoAdPacing())
        pacing.chapterEnded()
        pacing.save(to: defaults)
        #expect(HonbakoAdPacing.load(from: defaults) == pacing)
    }

    @Test("Only a copy from the App Store asks for real ads")
    func unit() {
        let own = "ca-app-pub-1/2"
        #expect(HonbakoAdUnit.unit(environment: .production, configured: own) == own)
        #expect(HonbakoAdUnit.unit(environment: .sandbox, configured: own) == HonbakoAdUnit.test, "TestFlight and App Review")
        #expect(HonbakoAdUnit.unit(environment: .xcode, configured: own) == HonbakoAdUnit.test)
        #expect(HonbakoAdUnit.unit(environment: .production, configured: nil) == nil)
        #expect(HonbakoAdUnit.unit(environment: .production, configured: "") == nil)
        #expect(HonbakoAdUnit.unit(environment: .production, configured: HonbakoAdUnit.test) == nil, "No test ads on the App Store")
        let shipped = Bundle.main.object(forInfoDictionaryKey: "HonbakoAdUnitID") as? String
        #if HONBAKO_ADS
        #expect(HonbakoAdUnit.unit(environment: .production, configured: shipped) == shipped)
        #endif
    }

    @Test("The ad page fits the paper it lies on, clear of the bars")
    func layout() {
        let card = UIView()
        card.heightAnchor.constraint(equalToConstant: 320).isActive = true
        let page = HonbakoAdPageView(card: card)
        page.title = "Chapter 5 End"
        for (bounds, insets) in [(CGRect(x: 0, y: 0, width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84)),
                                 (CGRect(x: 475, y: 0, width: 475, height: 669), UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 84)),
                                 (CGRect(x: 0, y: 0, width: 678, height: 466), .zero)] {
            page.lay(in: bounds, insets: insets)
            #expect(bounds.inset(by: insets).contains(page.frame), "\(page.frame) in \(bounds)")
            #expect(page.bounds.width <= HonbakoAdPageView.widest)
        }
    }

    @Test("Free sync stays with those who had it, and comes with Pro for everyone else")
    func syncAccess() throws {
        func fresh(_ body: (UserDefaults) throws -> Void) throws {
            let name = "HonbakoChapterAdTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            try body(defaults)
        }
        try fresh { defaults in
            defaults.set(true, forKey: HonbakoDefaults.freeSyncMigrationKey)
            HonbakoDefaults.register(in: defaults, cloudNote: false)
            #expect(HonbakoCloudSyncAccess.isAllowed(defaults: defaults, hasPro: false))
        }
        try fresh { defaults in
            HonbakoDefaults.register(in: defaults, cloudNote: false)
            HonbakoDefaults.register(in: defaults, cloudNote: false)
            #expect(!HonbakoCloudSyncAccess.isAllowed(defaults: defaults, hasPro: false))
            #expect(HonbakoCloudSyncAccess.isAllowed(defaults: defaults, hasPro: true))
            HonbakoDefaults.register(in: defaults, cloudNote: true)
            #expect(HonbakoCloudSyncAccess.isAllowed(defaults: defaults, hasPro: false))
        }
    }

    @Test("Pro is sold as one purchase, and says so")
    func onePurchase() {
        let offer = HonbakoPlanOffer(plan: .lifetime, displayPrice: "$24.99", price: 24.99, currencyCode: "USD")
        let state = HonbakoPlanBarState(offers: [offer], selected: HonbakoPlanBarState.preferredPlan(among: [offer]))
        #expect(state.selected == .lifetime && state.offers.count == 1)
        #expect(state.buttonTitle.contains("$24.99") && state.billedLine == nil && state.termsLine == nil)
        #expect(HonbakoPlanBarState(store: .shared, selected: .lifetime).offers.allSatisfy { $0.plan == .lifetime })
        #expect(HonbakoProFeature.cloudProgress.catalogID.map { id in HonbakoProCatalog.entries().contains { $0.id == id } } == true)
        for feature in [HonbakoProFeature.offline, .chapterAlerts, .cloudProgress] {
            #expect(HonbakoProCatalog.entries().contains { $0.id == feature.catalogID })
        }
    }

    #if HONBAKO_ADS
    @Test("An ad in hand is given only when due, and is the same page until it is seen")
    func handing() throws {
        let defaults = UserDefaults.standard, keys = [HonbakoProStore.cacheKey, "HonbakoDebugAdsOff"]
        let kept = keys.map { defaults.object(forKey: $0) }
        keys.forEach(defaults.removeObject)
        defer { for (key, value) in zip(keys, kept) { defaults.set(value, forKey: key) } }
        try #require(HonbakoChapterAds.shared.isOn)
        let ads = HonbakoChapterAds.shared
        ads.debugHold(card: UIView(), pacing: .init())
        #expect(ads.page(ending: "Chapter 1 End") == nil)
        var due = HonbakoAdPacing()
        due.chapterEnded(); due.chapterEnded()
        ads.debugHold(card: UIView(), pacing: due)
        let page = try #require(ads.page(ending: "Chapter 3 End"))
        #expect(ads.page(ending: "Chapter 3 End") === page)
        ads.shown(HonbakoAdPageView(card: UIView()))
        #expect(ads.debugHoldsAd, "Another page being seen doesn't spend this one")
        ads.shown(page)
        #expect(!ads.debugHoldsAd && ads.page(ending: "Chapter 4 End") == nil)
        HonbakoAdPacing().save()
    }
    #endif
}
