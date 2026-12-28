import Foundation

enum HonbakoRomajiChoice {
    static func isOn(for book: MangaIdentifier, in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key(book))
    }

    static func set(_ isOn: Bool, for book: MangaIdentifier, in defaults: UserDefaults = .standard) {
        if isOn { defaults.set(true, forKey: key(book)) } else { defaults.removeObject(forKey: key(book)) }
    }

    private static func key(_ book: MangaIdentifier) -> String {
        "Honbako.Reader.Romaji." + [book.sourceKey, book.mangaKey].map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
    }
}
