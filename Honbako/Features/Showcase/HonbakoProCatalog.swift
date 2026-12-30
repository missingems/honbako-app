import Foundation

enum HonbakoProCatalog {
    struct Entry: Identifiable, Equatable {
        let id: String
        let symbol: String
        let title: String
        let summary: String
        let story: String
        var screenshot: String?
    }

    struct Group: Identifiable, Equatable {
        let id: String
        let entries: [Entry]
    }

    static func groups() -> [Group] {
        var main: [Entry] = [
            .init(id: "offline", symbol: "arrow.down.circle", title: String(localized: "Offline Reading"),
                  summary: String(localized: "Download chapters and read them without a connection."),
                  story: String(localized: "Download the chapter you’re reading, or the whole book. Turn on Download New Chapters for a book, and up to 10 new chapters are saved over Wi-Fi, with room for more as you read. Downloaded chapters open with no connection, where the source allows downloads."), screenshot: "ShowcaseOffline"),
            .init(id: "cloudProgress", symbol: "icloud", title: String(localized: "iCloud Sync"),
                  summary: String(localized: "Keep your library and your place in every book on all your devices."),
                  story: String(localized: "Your library, bookmarks, reading progress and sources stay the same on your iPhone and iPad, and come back when you change devices. They are kept in your own iCloud.")),
            .init(id: "chapterAlerts", symbol: "bell.badge", title: String(localized: "Chapter Notifications"),
                  summary: String(localized: "Get a notification when a book you follow has a new chapter."),
                  story: String(localized: "Turn on notifications for the books you follow. When Honbako finds a new chapter, it tells you, and a tap opens that chapter."))
        ]
        #if HONBAKO_ADS
        main.insert(
            .init(id: "noAds", symbol: "book.pages", title: String(localized: "No Ads"),
                  summary: String(localized: "Chapters run on into the next with nothing in between."),
                  story: String(localized: "Without Pro, an ad appears after some chapters. With Pro there are none, anywhere in Honbako.")), at: 0)
        #endif
        var extras: [Entry] = [
            .init(id: "widgets", symbol: "widget.small", title: String(localized: "All Widgets"),
                  summary: String(localized: "Put today’s reading time and new chapters on your Home Screen."),
                  story: String(localized: "The Continue Reading and Library widgets are free. Pro adds Reading Time, which shows how long you read today, New Chapters, which lists what came out for the books you follow, and new chapter counts on the Library shelf."), screenshot: "ShowcaseWidgets"),
            .init(id: "coverDisplay", symbol: "book.closed", title: String(localized: "Duo Cover Display"),
                  summary: String(localized: "Show the manga’s cover on the outside of iPhone Duo while you read."),
                  story: String(localized: "Open iPhone Duo to read and the outer display shows the cover of your manga, like holding the real book. Set it for the whole library or one manga at a time."))
        ]
        if HonbakoJapaneseTextRecognizer.readsColumns {
            extras.insert(
                .init(id: "japaneseGuide", symbol: "character.book.closed", title: String(localized: "Japanese Reading Guide"),
                      summary: String(localized: "See readings over Japanese words, then tap one to hear or translate it."),
                      story: String(localized: "Romaji appears over the words on a Japanese manga page. Tap a word for its kana reading, listen to it at normal or slow speed, and translate the phrase when you want to check yourself."), screenshot: "ShowcaseJapaneseGuide"), at: 0)
        }
        return [Group(id: "main", entries: main), Group(id: "extras", entries: extras)]
    }

    static func groups(leading feature: HonbakoProFeature?) -> [Group] {
        let groups = groups()
        guard let id = feature?.catalogID, let wanted = groups.flatMap(\.entries).first(where: { $0.id == id }) else { return groups }
        return groups.enumerated().map { index, group in
            let others = group.entries.filter { $0.id != id }
            return Group(id: group.id, entries: index == 0 ? [wanted] + others : others)
        }.filter { !$0.entries.isEmpty }
    }

    static func entries() -> [Entry] {
        groups().flatMap(\.entries)
    }

    static func items() -> [HonbakoShowcaseItem] {
        entries().enumerated().map { index, entry in
            HonbakoShowcaseItem(id: entry.id, title: entry.title, summary: entry.summary, story: entry.story,
                                symbol: entry.symbol, hue: HonbakoShowcaseItem.hue(index),
                                media: entry.screenshot.map { .screenshot($0) } ?? .symbol)
        }
    }
}

extension HonbakoProFeature {
    var catalogID: String? {
        switch self {
        case .noAds: "noAds"
        case .offline: "offline"
        case .chapterAlerts: "chapterAlerts"
        case .coverDisplay: "coverDisplay"
        case .japaneseGuide: "japaneseGuide"
        case .widgets: "widgets"
        case .cloudProgress: "cloudProgress"
        }
    }
}
