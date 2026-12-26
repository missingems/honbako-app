import Foundation

struct HonbakoLibraryShelfOutline: Equatable {
    static let storageKey = "Honbako.Library.ShelfOutline.v1"

    static let known = 60

    let bookCount: Int
    let hardbacks: [Bool]

    init(bookCount: Int, hardbacks: [Bool] = []) {
        self.bookCount = max(0, bookCount)
        self.hardbacks = Array(hardbacks.prefix(Self.known))
    }

    init(shelves: HonbakoLibraryShelves) {
        self.init(bookCount: shelves.visibleCount(hideFinished: false),
                  hardbacks: (shelves.reading + shelves.finished).prefix(Self.known).map { HonbakoBoundBook.binding(of: $0) == .hardback })
    }

    func isHardback(_ place: Int) -> Bool { hardbacks.indices.contains(place) && hardbacks[place] }

    static func load(from defaults: UserDefaults = .standard) -> Self? {
        guard let stored = defaults.array(forKey: storageKey) as? [[String: Any]] else { return nil }
        return Self(bookCount: stored.reduce(0) { $0 + max(0, $1["count"] as? Int ?? 0) },
                    hardbacks: stored.first?["hardbacks"] as? [Bool] ?? [])
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(bookCount > 0 ? [["kind": "", "count": bookCount, "hardbacks": hardbacks]] : [], forKey: Self.storageKey)
    }
}
