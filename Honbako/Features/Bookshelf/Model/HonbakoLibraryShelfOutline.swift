import Foundation

struct HonbakoLibraryShelfOutline: Equatable {
    static let storageKey = "Honbako.Library.ShelfOutline.v1"

    let bookCount: Int

    init(bookCount: Int) {
        self.bookCount = max(0, bookCount)
    }

    init(shelves: HonbakoLibraryShelves) {
        self.init(bookCount: shelves.visibleCount(hideFinished: false))
    }

    static func load(from defaults: UserDefaults = .standard) -> Self? {
        guard let stored = defaults.array(forKey: storageKey) as? [[String: Any]] else { return nil }
        return Self(bookCount: stored.reduce(0) { $0 + max(0, $1["count"] as? Int ?? 0) })
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(bookCount > 0 ? [["kind": "", "count": bookCount]] : [], forKey: Self.storageKey)
    }
}
