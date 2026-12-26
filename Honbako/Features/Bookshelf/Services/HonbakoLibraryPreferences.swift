import Foundation

enum HonbakoLibraryPreferences {
    static let hideFinishedBooksKey = "Honbako.Library.HideFinishedBooks"

    static func firstBooks(_ count: Int, of library: HonbakoLibrarySnapshot, positions: [String],
                           defaults: UserDefaults = .standard) -> [HonbakoBook] {
        let format = defaults.string(forKey: HonbakoLibraryFormatFilter.storageKey).flatMap(HonbakoBookFormat.init(rawValue:))
        let tag = HonbakoLibraryTagFilter.resolved(defaults.string(forKey: HonbakoLibraryTagFilter.storageKey) ?? "",
                                                   among: library.userTags, books: library.saved)
        let sort = defaults.string(forKey: HonbakoLibrarySort.storageKey).flatMap(HonbakoLibrarySort.init(rawValue:))
        let shelves = HonbakoLibraryShelves(books: library.saved.filtered(by: format).filtered(byTag: tag),
                                            stableIDs: positions, sort: sort ?? .newChapters)
        return Array((shelves.reading + shelves.finished).prefix(count))
    }
}
