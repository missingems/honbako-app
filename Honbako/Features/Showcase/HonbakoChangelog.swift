import Foundation

struct HonbakoChangelog: Identifiable, Equatable {
    struct Item: Identifiable, Equatable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
        var screenshot: String?
        var needsPro = false
    }

    let version: String
    let items: [Item]

    var id: String { version }

    static var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static var hasDeviceExtensions: Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        JavaExtensionRuntime.isAvailable
        #else
        false
        #endif
    }

    static func all(deviceExtensions: Bool = hasDeviceExtensions, duo: Bool = HonbakoDeviceModel.isPhoneDuo) -> [HonbakoChangelog] {
        var items: [Item] = [
            .init(id: "1.0.2.chips", symbol: "square.stack.3d.up", title: String(localized: "Sources on the Main Screen"),
                  detail: String(localized: "Each source you add gets a chip under the title. Tap one to browse that source, and tap Library to come back to your shelf."),
                  screenshot: "WhatsNewChips"),
            .init(id: "1.0.2.tags", symbol: "tag", title: String(localized: "Tags on the Main Screen"),
                  detail: String(localized: "Each tag on your books gets a chip next to Library. Tap one to see only those books."),
                  screenshot: "WhatsNewTags"),
            .init(id: "1.0.2.search", symbol: "magnifyingglass", title: String(localized: "Search from Your Shelf"),
                  detail: String(localized: "Your books and your sources, in one search. Tap + on a cover to add it."),
                  screenshot: "WhatsNewSearch"),
            .init(id: "1.0.2.color", symbol: "paintpalette", title: String(localized: "Colors from Your Covers"),
                  detail: String(localized: "Honbako takes its color from the book you read last.")),
            .init(id: "1.0.2.opening", symbol: "book", title: String(localized: "Books Open Like Books"),
                  detail: String(localized: "A book now tips back, flips through its pages to your place and opens there.")),
            .init(id: "1.0.2.errors", symbol: "wrench.and.screwdriver", title: String(localized: "Clearer Errors"),
                  detail: String(localized: "When a book can’t open, Honbako says why and offers the fix, such as reconnecting a server or adding its source again.")),
            .init(id: "1.0.2.lifetime", symbol: "infinity", title: String(localized: "Pay Once for Pro"),
                  detail: String(localized: "Honbako Pro is now one purchase that never renews. If you already subscribe, your plan keeps working."),
                  needsPro: true)
        ]
        if deviceExtensions {
            items.append(.init(id: "1.0.2.extensions", symbol: "puzzlepiece.extension",
                title: String(localized: "Extensions on This Device"),
                detail: String(localized: "Extensions can run on your iPhone. You agree to their terms first, 18+ extensions stay hidden until you turn them on, and Honbako limits what an extension can do.")))
        }
        return [HonbakoChangelog(version: "1.1.2", items: version112(duo: duo)),
                HonbakoChangelog(version: "1.0.2", items: items)].filter { !$0.items.isEmpty }
    }

    private static func version112(duo: Bool) -> [Item] {
        var items: [Item] = [
            .init(id: "1.1.2.shelf", symbol: "books.vertical", title: String(localized: "Your Library on the Home Screen"),
                  detail: String(localized: "A new widget stands your books on a shelf, the one you read last first. With Pro, books with new chapters come next.")),
            .init(id: "1.1.2.watch", symbol: "applewatch", title: String(localized: "Turn Pages from Apple Watch"),
                  detail: String(localized: "Open a book on your iPhone and Honbako on your watch. Tap or slide on the watch to turn the page.")),
            .init(id: "1.1.2.steps", symbol: "text.line.first.and.arrowtriangle.forward", title: String(localized: "Sentence by Sentence"),
                  detail: String(localized: "A novel can now show one sentence, or one word, at a time. Step with a tap, or press Play and set the speed.")),
            .init(id: "1.1.2.sharpen", symbol: "sparkles.rectangle.stack", title: String(localized: "Sharpen Pages"),
                  detail: String(localized: "Small or blurry pages can be drawn sharper on your device. Turn it on in Reading Options, under More.")),
            .init(id: "1.1.2.downloads", symbol: "arrow.down.circle", title: String(localized: "New Chapters Download Themselves"),
                  detail: String(localized: "Turn on Download New Chapters for a book, and up to 10 new chapters are saved over Wi-Fi as you read."),
                  needsPro: true)
        ]
        if duo {
            items.insert(
                .init(id: "1.1.2.back", symbol: "hand.draw", title: String(localized: "Turn Pages from the Back"),
                      detail: String(localized: "With iPhone Duo open, swipe a finger across the outer display behind the book. Turn it on in Reading Options, under More.")), at: 0)
        }
        if HonbakoJapaneseTextRecognizer.readsColumns {
            items.append(
                .init(id: "1.1.2.romaji", symbol: "character.book.closed", title: String(localized: "Romaji for Every Japanese Book"),
                      detail: String(localized: "Romaji on Page now works for your own files and your server’s books. It is larger, and easier to see on dark art."),
                      needsPro: true))
        }
        return items
    }

    static func entry(for version: String?, in changelog: [HonbakoChangelog] = all()) -> HonbakoChangelog? {
        guard let version else { return nil }
        return changelog.first { $0.version == version }
    }

    var showcaseItems: [HonbakoShowcaseItem] {
        items.enumerated().map { index, item in
            HonbakoShowcaseItem(id: item.id, title: item.title, summary: item.detail, symbol: item.symbol,
                                hue: HonbakoShowcaseItem.hue(index),
                                media: item.screenshot.map { .screenshot($0) } ?? .symbol, needsPro: item.needsPro)
        }
    }
}

enum HonbakoWhatsNewGate {
    static let seenVersionKey = "Honbako.WhatsNew.SeenVersion"

    static func entryToPresent(currentVersion: String?, seenVersion: String?, welcomeCompleted: Bool,
                               isTesting: Bool, changelog: [HonbakoChangelog] = HonbakoChangelog.all()) -> HonbakoChangelog? {
        guard !isTesting, welcomeCompleted, let currentVersion else { return nil }
        if let seenVersion, !isVersion(seenVersion, olderThan: currentVersion) { return nil }
        return HonbakoChangelog.entry(for: currentVersion, in: changelog)
    }

    static func isVersion(_ version: String, olderThan other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedAscending
    }

    static func markSeen(_ version: String?, in defaults: UserDefaults) {
        guard let version else { return }
        if let seen = defaults.string(forKey: seenVersionKey), !isVersion(seen, olderThan: version) { return }
        defaults.set(version, forKey: seenVersionKey)
    }

    static func isTesting(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }
}
