import Foundation
import HonbakoKit

enum HonbakoHomeChip: Identifiable, Hashable {
    case library
    case tag(String)
    case source(key: String, name: String)

    static let libraryID = "library"

    var id: String {
        switch self {
        case .library: Self.libraryID
        case .tag(let name): "tag." + HonbakoTagName.key(name)
        case .source(let key, _): "source." + key
        }
    }

    var title: String {
        switch self {
        case .library: String(localized: "Library")
        case .tag(let name): name
        case .source(_, let name): name
        }
    }

    var sourceKey: String? {
        if case .source(let key, _) = self { return key }
        return nil
    }

    var tagName: String? {
        if case .tag(let name) = self { return name }
        return nil
    }
}

struct HonbakoHomeSource: Equatable, Sendable {
    let key: String
    let name: String
    var languages: [String] = []
    var providesListings = true
}

extension HonbakoHomeSource {
    init(_ source: HonbakoKit.Source) {
        self.init(key: source.key, name: source.name, languages: source.languages,
                  providesListings: source.provider.offersListings)
    }
}

extension HonbakoHomeChip {
    static let ownContentKeys: Set<String> = [FilesSource.key]

    static func chips(for sources: [HonbakoHomeSource], excluding excluded: Set<String> = ownContentKeys,
                      languageName: (String) -> String = SourceLanguage.displayName(for:)) -> [HonbakoHomeChip] {
        var seen: Set<String> = []
        let browsable = sources.filter {
            $0.providesListings && !excluded.contains($0.key) && seen.insert($0.key).inserted
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
        }
        var counts: [String: Int] = [:]
        for source in browsable { counts[source.name, default: 0] += 1 }
        return [.library] + browsable.map { source -> HonbakoHomeChip in
            if counts[source.name, default: 0] > 1, source.languages.count == 1, let language = source.languages.first {
                return .source(key: source.key, name: "\(source.name) (\(languageName(language)))")
            }
            return .source(key: source.key, name: source.name)
        }
    }

    static func selection(_ id: String, among chips: [HonbakoHomeChip]) -> String {
        chips.contains { $0.id == id } ? id : libraryID
    }
}

extension HonbakoHomeChip {
    static func tagChips(tags: [String], books: [HonbakoBook]) -> [HonbakoHomeChip] {
        let used = Set(books.flatMap { $0.userTags.map(HonbakoTagName.key) })
        var seen: Set<String> = []
        return tags.filter {
            let key = HonbakoTagName.key($0)
            return used.contains(key) && seen.insert(key).inserted
        }.map(HonbakoHomeChip.tag)
    }

    static func inserting(_ tags: [HonbakoHomeChip], into chips: [HonbakoHomeChip]) -> [HonbakoHomeChip] {
        guard !tags.isEmpty else { return chips }
        let rest = chips.filter { $0 != .library }
        return [.library] + tags + rest
    }

    static func highlighted(selectionID: String, tag: String?, among chips: [HonbakoHomeChip]) -> String {
        if selectionID != libraryID, chips.contains(where: { $0.id == selectionID }) { return selectionID }
        if let tag, let chip = chips.first(where: { $0.tagName.map { HonbakoTagName.matches($0, tag) } ?? false }) {
            return chip.id
        }
        return libraryID
    }
}
