@testable import Honbako
import Foundation
import StoreKit
import SwiftUI
import Testing
import UIKit

struct HonbakoProCatalogTests {
    private static var gates: [String: (file: String, needle: String)] {
        var gates = everyBuild
        #if HONBAKO_ADS
        gates["noAds"] = ("Honbako/Features/Ads/HonbakoChapterAds.swift", "return !HonbakoProStore.cachedHasPro")
        #endif
        if !HonbakoJapaneseTextRecognizer.readsColumns { gates["japaneseGuide"] = nil }
        return gates
    }
    private static let everyBuild: [String: (file: String, needle: String)] = [
        "cloudProgress": ("Honbako/Core/Database/LibraryDatabase.swift", "HonbakoCloudSyncAccess.isAllowed()"),
        "japaneseGuide": ("Honbako/Features/Reader/HonbakoReaderSeriesSettings.swift", "requestPro(.japaneseGuide); return"),
        "offline": ("Honbako/Core/Offline/OfflineKeeper.swift", "() async -> Bool = { await HonbakoProStore.shared.hasPro }"),
        "chapterAlerts": ("Honbako/Features/Reader/HonbakoReaderActionsView.swift", "!pro.hasPro { requestPro(.chapterAlerts) }"),
        "widgets": ("Honbako/Core/Widgets/Shared/HonbakoReadingTimeWidgetView.swift", "snapshot.hasPro(at: date)"),
        "coverDisplay": ("Honbako/Features/Bookshelf/Components/HonbakoMangaCoverModeControl.swift", "guard choice != .enabled || pro.hasPro else { requestPro(); return }")
    ]

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    @Test("Every paywall entry is gated by Pro in the code that provides it")
    func entriesAreGated() throws {
        for entry in HonbakoProCatalog.entries() {
            let gate = try #require(Self.gates[entry.id], "No gate recorded for \(entry.id)")
            let source = try String(contentsOf: Self.root.appendingPathComponent(gate.file), encoding: .utf8)
            #expect(source.contains(gate.needle), "\(entry.id) is no longer gated in \(gate.file)")
        }
        #expect(Set(HonbakoProCatalog.entries().map(\.id)) == Set(Self.gates.keys))
    }

    @Test("Free features are not sold, and each locked feature has its page")
    func featuresMapToEntries() {
        let ids = Set(HonbakoProCatalog.entries().map(\.id))
        for feature in [HonbakoProFeature.offline, .cloudProgress, .chapterAlerts, .coverDisplay, .widgets] {
            #expect(feature.catalogID.map(ids.contains) == true)
        }
        #expect(ids.contains("japaneseGuide") == HonbakoJapaneseTextRecognizer.readsColumns, "Sold only where it works")
        let titles = HonbakoProCatalog.entries().map(\.title).joined(separator: " ")
        for free in ["Library", "MCP", "Extension", "Continue Reading"] { #expect(!titles.contains(free)) }
    }

    @Test("The feature someone asked for is the first row, and nothing is lost or repeated")
    func askedForFeatureLeads() {
        let all = HonbakoProCatalog.groups().flatMap(\.entries).map(\.id)
        for feature in [HonbakoProFeature.offline, .widgets, .japaneseGuide] where feature.catalogID.map(all.contains) == true {
            let ids = HonbakoProCatalog.groups(leading: feature).flatMap(\.entries).map(\.id)
            #expect(ids.first == feature.catalogID && ids.count == all.count && Set(ids) == Set(all))
        }
        #expect(HonbakoProCatalog.groups(leading: nil) == HonbakoProCatalog.groups())
    }

    @Test("Rows and pages share ids, and every entry has words for both")
    func itemsFollowEntries() {
        let entries = HonbakoProCatalog.entries()
        let items = HonbakoProCatalog.items()
        #expect(items.map(\.id) == entries.map(\.id))
        #expect(Set(items.map(\.id)).count == items.count)
        for item in items {
            #expect(!item.title.isEmpty && !item.summary.isEmpty && !item.story.isEmpty)
            #expect(!item.needsPro)
        }
        #expect(HonbakoProCatalog.groups().allSatisfy { !$0.entries.isEmpty })
    }

    @Test("Copy never names another app or a third party's repository")
    func copyStaysNeutral() {
        let words = (HonbakoProCatalog.entries().flatMap { [$0.title, $0.summary, $0.story] }
            + HonbakoChangelog.all(deviceExtensions: true).flatMap(\.items).flatMap { [$0.title, $0.detail] }).joined(separator: " ")
        for banned in ["Aidoku", "Keiyoushi", "Mihon", "Tachiyomi", "Suwayomi", "!"] { #expect(!words.contains(banned)) }
    }
}

struct HonbakoChangelogTests {
    @Test("1.0.2 lists what shipped, and on-device extensions only where the build has them")
    func entries() throws {
        let with = try #require(HonbakoChangelog.entry(for: "1.0.2", in: HonbakoChangelog.all(deviceExtensions: true)))
        let without = try #require(HonbakoChangelog.entry(for: "1.0.2", in: HonbakoChangelog.all(deviceExtensions: false)))
        #expect(with.items.map(\.id) == ["1.0.2.chips", "1.0.2.tags", "1.0.2.search", "1.0.2.color", "1.0.2.opening", "1.0.2.errors", "1.0.2.lifetime", "1.0.2.extensions"])
        #expect(without.items.map(\.id) == with.items.map(\.id).filter { $0 != "1.0.2.extensions" })
        #expect(HonbakoChangelog.entry(for: "9.9.9") == nil && HonbakoChangelog.entry(for: nil) == nil)
    }

    @Test("1.1.2 comes first, and turning pages from the back is only told on iPhone Duo")
    func newest() throws {
        let duo = HonbakoChangelog.all(duo: true)[0], other = HonbakoChangelog.all(duo: false)[0]
        #expect(duo.version == "1.1.2" && other.version == "1.1.2")
        #expect(duo.items.first?.id == "1.1.2.back" && Array(duo.items.dropFirst()) == other.items)
        #expect(other.items.first?.id == "1.1.2.shelf" && !other.items.contains { $0.id == "1.1.2.back" })
        for item in duo.items { #expect(UIImage(systemName: item.symbol) != nil, "\(item.symbol) is no symbol") }
    }

    @Test("Each change becomes one page with the same words, and Pro changes offer Pro")
    func adapter() throws {
        let entry = try #require(HonbakoChangelog.entry(for: "1.0.2", in: HonbakoChangelog.all(deviceExtensions: true)))
        let items = entry.showcaseItems
        #expect(items.map(\.id) == entry.items.map(\.id))
        #expect(Set(items.map(\.id)).count == items.count)
        for (item, change) in zip(items, entry.items) {
            #expect(item.title == change.title && item.summary == change.detail && item.pageText == change.detail)
            #expect(item.needsPro == change.needsPro)
            #expect(item.media == (change.screenshot.map { .screenshot($0) } ?? .symbol))
        }
        #expect(items.filter(\.needsPro).map(\.id) == ["1.0.2.lifetime"])
        #expect(HonbakoShowcaseItem.position(of: items[1].id, in: items) == "2 of \(items.count)")
        #expect(HonbakoShowcaseItem.position(of: items[0].id, in: [items[0]]) == nil)
        #expect(HonbakoShowcaseItem.position(of: "missing", in: items) == nil)
    }

    @Test("Every screenshot a page names is in the app")
    @MainActor
    func screenshotsAreBundled() {
        let items = HonbakoProCatalog.items()
            + HonbakoChangelog.all(deviceExtensions: true).flatMap(\.showcaseItems)
        var pictures = 0
        for item in items {
            guard case .screenshot(let name) = item.media else { continue }
            pictures += 1
            #expect(UIImage(named: name) != nil, "\(name) is missing from the asset catalog")
            #expect(HonbakoShowcaseStage.image(for: item, duo: true) != nil, "iPhone Duo falls back to the iPhone picture")
        }
        #expect(pictures == (HonbakoJapaneseTextRecognizer.readsColumns ? 6 : 5))
    }

    @Test("Hues repeat instead of running out")
    func hues() {
        #expect(HonbakoShowcaseItem.hue(0) == HonbakoShowcaseItem.hue(HonbakoShowcaseItem.hues.count))
        #expect(HonbakoShowcaseItem.hues.contains(HonbakoShowcaseItem.hue(-1)))
    }
}

struct HonbakoWhatsNewGateTests {
    private static let log = [HonbakoChangelog(version: "1.0.2", items: [
        .init(id: "a", symbol: "book", title: "A", detail: "B")
    ])]

    private func entry(current: String? = "1.0.2", seen: String?, welcomed: Bool, testing: Bool = false) -> HonbakoChangelog? {
        HonbakoWhatsNewGate.entryToPresent(currentVersion: current, seenVersion: seen, welcomeCompleted: welcomed,
                                          isTesting: testing, changelog: Self.log)
    }

    @Test("A new installation sees nothing, during the welcome or after it")
    func firstInstall() throws {
        #expect(entry(seen: nil, welcomed: false) == nil)
        let name = "HonbakoWhatsNewGateTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        HonbakoWhatsNewGate.markSeen("1.0.2", in: defaults)
        #expect(entry(seen: defaults.string(forKey: HonbakoWhatsNewGate.seenVersionKey), welcomed: true) == nil)
    }

    @Test("Someone who updated sees the new version once")
    func update() throws {
        #expect(entry(seen: nil, welcomed: true)?.version == "1.0.2")
        #expect(entry(seen: "1.0.1", welcomed: true)?.version == "1.0.2")
        #expect(entry(seen: "1.0.2", welcomed: true) == nil)
        #expect(entry(seen: "1.0.10", welcomed: true) == nil)
    }

    @Test("Nothing shows during onboarding, in tests, or for a version with no entry")
    func quietCases() {
        #expect(entry(seen: "1.0.1", welcomed: false) == nil)
        #expect(entry(seen: "1.0.1", welcomed: true, testing: true) == nil)
        #expect(entry(current: "1.0.3", seen: "1.0.2", welcomed: true) == nil)
        #expect(entry(current: nil, seen: nil, welcomed: true) == nil)
        #expect(HonbakoWhatsNewGate.isTesting(environment: ["XCTestConfigurationFilePath": "x"]))
        #expect(!HonbakoWhatsNewGate.isTesting(environment: [:]))
    }

    @Test("The seen version never moves backwards, and versions compare by number")
    func seenVersion() throws {
        let name = "HonbakoWhatsNewGateTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        HonbakoWhatsNewGate.markSeen(nil, in: defaults)
        #expect(defaults.string(forKey: HonbakoWhatsNewGate.seenVersionKey) == nil)
        HonbakoWhatsNewGate.markSeen("1.0.10", in: defaults)
        HonbakoWhatsNewGate.markSeen("1.0.2", in: defaults)
        #expect(defaults.string(forKey: HonbakoWhatsNewGate.seenVersionKey) == "1.0.10")
        #expect(HonbakoWhatsNewGate.isVersion("1.0.2", olderThan: "1.0.10"))
        #expect(!HonbakoWhatsNewGate.isVersion("1.0.2", olderThan: "1.0.2"))
    }
}

@MainActor
struct HonbakoRowScrollTests {
    @Test("A press that turned into a scroll opens nothing, and the next tap does")
    func scrollTakesTheFinger() async throws {
        let scroll = HonbakoRowScroll()
        #expect(!scroll.tookTheFinger)
        scroll.follow(.tracking)
        #expect(!scroll.tookTheFinger, "A finger resting on a row may still be a tap")
        scroll.follow(.interacting)
        #expect(scroll.isMoving && scroll.tookTheFinger)
        scroll.follow(.decelerating)
        #expect(!scroll.isMoving && scroll.tookTheFinger, "The press may come just after the scroll ends")
        scroll.follow(.idle)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!scroll.tookTheFinger)
    }
}

@MainActor
struct HonbakoDeviceFrameTests {
    @Test("The drawn device is a little wider in proportion than its screen")
    func aspect() {
        let phone = HonbakoDeviceFrame.aspect(screen: CGSize(width: 1206, height: 2622))
        #expect(phone > 1206.0 / 2622.0 && phone < 0.5)
        #expect(HonbakoDeviceFrame.aspect(screen: CGSize(width: 2853, height: 2007)) > 1)
        #expect(HonbakoDeviceFrame.aspect(screen: .zero) == 0.5)
    }

    @Test("Texts about this device name the iPad on an iPad")
    func namesTheDevice() {
        #expect("Host on This iPhone".naming(isPad: true) == "Host on This iPad")
        #expect("このiPhoneでホスト".naming(isPad: true) == "このiPadでホスト")
        #expect("Host on This iPhone".naming(isPad: false) == "Host on This iPhone")
        for both in ["the same on your iPhone and iPad", "the outside of iPhone Duo"] { #expect(both.naming(isPad: true) == both) }
    }
}
