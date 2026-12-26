import Foundation
import HonbakoKit

enum ReadingMode: Int {
    case rtl = 1, ltr = 2, vertical = 3, webtoon = 4, continuous = 5

    static let preferenceKey = "Reader.readingMode"

    static func preferenceKey(for mangaID: MangaIdentifier) -> String {
        "\(preferenceKey).\(mangaID)"
    }

    static func sourceMode(viewer: Viewer, fallback: Self = .rtl) -> Self {
        switch viewer {
        case .leftToRight: .ltr
        case .rightToLeft: .rtl
        case .vertical: .vertical
        case .webtoon: .webtoon
        case .unknown: fallback
        }
    }

    var scrolls: Bool { self == .vertical || self == .webtoon || self == .continuous }

    static func resolve(series: String?, default preference: String?, source: Self,
                        sourceDecidesReader: Bool = true) -> Self {
        func mode(_ selection: String?) -> Self? { selection == "scroll" ? .webtoon : selection.flatMap(Self.init) }
        let usual = mode(preference).flatMap { !sourceDecidesReader || $0.scrolls == source.scrolls ? $0 : nil }
        let resolved = mode(series) ?? usual ?? source
        return resolved == .vertical ? .continuous : resolved
    }

    struct Series: Equatable {
        let mode: ReadingMode
        let source: ReadingMode
        let sourceDecidesReader: Bool
    }

    static func series(_ mangaID: MangaIdentifier, viewer: Viewer, savedViewer: Self?,
                       defaults: UserDefaults = .standard) -> Series {
        let source = sourceMode(viewer: viewer, fallback: savedViewer ?? .rtl)
        let decides = viewer != .unknown || savedViewer != nil
        let mode = resolve(series: defaults.string(forKey: preferenceKey(for: mangaID)),
                           default: defaults.string(forKey: preferenceKey), source: source, sourceDecidesReader: decides)
        return Series(mode: mode, source: source, sourceDecidesReader: decides)
    }

    @MainActor
    static func savedViewer(for mangaID: MangaIdentifier) -> Self? {
        LibraryDatabase.shared.onScreen.book(mangaID).row.flatMap { Self(rawValue: Int($0.viewer)) }
    }

    static let choices: [(name: String, title: String)] = [
        ("default", "general.automatic"), ("rtl", "reader.mode.rightToLeft"), ("ltr", "reader.mode.leftToRight"),
        ("webtoon", "reader.mode.webtoon"), ("continuous", "reader.mode.scrollWithGaps"),
    ]

    static func choice(saved: String?) -> String {
        switch saved {
        case nil, "auto", "default": "default"
        case "vertical": "continuous"
        case "scroll": "webtoon"
        case let saved?: saved
        }
    }

    init?(_ stringValue: String) {
        let names: [String: Self] = ["rtl": .rtl, "ltr": .ltr, "vertical": .vertical, "webtoon": .webtoon, "continuous": .continuous]
        guard let mode = names[stringValue] else { return nil }
        self = mode
    }
}
