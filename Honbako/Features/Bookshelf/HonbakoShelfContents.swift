import Combine
import Foundation

@MainActor
final class HonbakoShelfContents: ObservableObject {
    @Published private(set) var library: [HonbakoBook]
    @Published private(set) var userTags: [String]
    @Published private(set) var loadState: HonbakoLibraryLoadState
    private var known = Known()
    private var following: Set<AnyCancellable> = []

    private struct Known {
        var ids: Set<MangaIdentifier>?
        var formats: [HonbakoBookFormat]?
        var tagChips: [HonbakoHomeChip]?
        var tag: (choice: String, name: String?)?
        var tint: (tag: String?, books: [HonbakoBook])?
    }

    init(_ store: HonbakoLibraryStore) {
        library = store.library
        userTags = store.userTags
        loadState = store.loadState
        store.$library.dropFirst().sink { [weak self] in
            guard let self, library != $0 else { return }
            library = $0
            known = Known()
        }.store(in: &following)
        store.$userTags.dropFirst().sink { [weak self] in
            guard let self, userTags != $0 else { return }
            userTags = $0
            known = Known()
        }.store(in: &following)
        store.$loadState.dropFirst().sink { [weak self] in
            guard let self, loadState != $0 else { return }
            loadState = $0
        }.store(in: &following)
    }

    var ids: Set<MangaIdentifier> {
        if let ids = known.ids { return ids }
        let ids = Set(library.map(\.id))
        known.ids = ids
        return ids
    }

    var formats: [HonbakoBookFormat] {
        if let formats = known.formats { return formats }
        let formats = HonbakoBookFormat.available(in: library)
        known.formats = formats
        return formats
    }

    func tagChips(remembering choice: String) -> [HonbakoHomeChip] {
        guard loadState == .loaded else { return choice.isEmpty ? [] : [.tag(choice)] }
        if let chips = known.tagChips { return chips }
        let chips = HonbakoHomeChip.tagChips(tags: userTags, books: library)
        known.tagChips = chips
        return chips
    }

    func tag(for choice: String) -> String? {
        guard loadState == .loaded else { return choice.isEmpty ? nil : choice }
        if let tag = known.tag, tag.choice == choice { return tag.name }
        let name = HonbakoLibraryTagFilter.resolved(choice, among: userTags, books: library)
        known.tag = (choice, name)
        return name
    }

    func tintBooks(tag: String?) -> [HonbakoBook] {
        if let tint = known.tint, tint.tag == tag { return tint.books }
        let shown = library.filtered(byTag: tag)
        let recent = shown.filter { $0.lastRead != nil }.max { ($0.lastRead ?? .distantPast) < ($1.lastRead ?? .distantPast) }
        var seen: Set<MangaIdentifier> = []
        let books = ([recent].compactMap { $0 } + shown.prefix(5)).filter { seen.insert($0.id).inserted }
        known.tint = (tag, books)
        return books
    }
}
