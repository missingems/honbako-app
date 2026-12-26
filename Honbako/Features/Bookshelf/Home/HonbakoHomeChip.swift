import Foundation
import HonbakoKit

enum HonbakoHomeChip: Identifiable, Hashable {
    case library
    case tag(String)
    case source(key: String, name: String)
    case site(HonbakoHomeSite)

    static let libraryID = "library"

    var id: String {
        switch self {
        case .library: Self.libraryID
        case .tag(let name): "tag." + HonbakoTagName.key(name)
        case .source(let key, _): "source." + key
        case .site(let site): site.id
        }
    }

    var title: String {
        switch self {
        case .library: String(localized: "Library")
        case .tag(let name): name
        case .source(_, let name): name
        case .site(let site): site.name
        }
    }

    var gridTitle: String {
        guard case .site(let site) = self, let language = site.language else { return title }
        return "\(site.name) (\(language.name))"
    }

    var sourceKey: String? {
        switch self {
        case .source(let key, _): key
        case .site(let site): site.key
        case .library, .tag: nil
        }
    }

    var sourceKeys: [String] {
        if case .site(let site) = self { return site.languages.map(\.key) }
        return sourceKey.map { [$0] } ?? []
    }

    var tagName: String? {
        if case .tag(let name) = self { return name }
        return nil
    }
}

struct HonbakoHomeSite: Hashable {
    struct Language: Identifiable, Hashable {
        let key: String
        let name: String
        var id: String { key }
    }

    let id: String
    let name: String
    let languages: [Language]
    var key: String

    var language: Language? { languages.first { $0.key == key } }

    func read(in language: Language) -> Self {
        var site = self
        site.key = language.key
        return site
    }

    static func firstChoice(among codes: [String], preferred: [String]) -> Int? {
        func parts(_ code: String) -> Locale.Language {
            Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier)
        }
        let offered = codes.map(parts)
        for code in preferred + ["en"] {
            if let exact = codes.firstIndex(where: { $0.lowercased() == code.lowercased() }) { return exact }
            let wanted = parts(code)
            let near = offered.indices.filter { offered[$0].languageCode == wanted.languageCode }
            let script = near.filter { offered[$0].script == wanted.script }
            if let best = script.first(where: { offered[$0].region == wanted.region }) ?? script.first ?? near.first { return best }
        }
        return codes.indices.first
    }
}

struct HonbakoHomeSource: Equatable, Sendable {
    let key: String
    let name: String
    var languages: [String] = []
    var providesListings = true
    var origin: String?

    var siteName: String {
        guard languages.count == 1 else { return name }
        let suffix = " (\(languages[0]))"
        return name.lowercased().hasSuffix(suffix.lowercased()) ? String(name.dropLast(suffix.count)) : name
    }

    var siteID: String? {
        guard let origin, languages.count == 1 else { return nil }
        return "site.\(origin).\(siteName)"
    }
}

extension HonbakoHomeSource {
    init(_ source: HonbakoKit.Source) {
        self.init(key: source.key, name: source.name, languages: source.languages,
                  providesListings: source.provider.offersListings, origin: Self.origin(of: source))
    }

    private static func origin(of source: HonbakoKit.Source) -> String? {
        #if HONBAKO_JAVA_EXTENSIONS
        if let runner = source.provider as? JavaExtensionRunner { return runner.packageName }
        #endif
        return SuwayomiExtensionSources.parts(of: source.key)?.server
    }
}

extension HonbakoHomeChip {
    static let ownContentKeys: Set<String> = [FilesSource.key]

    static func chips(for sources: [HonbakoHomeSource], excluding excluded: Set<String> = ownContentKeys,
                      reading: [String: String] = [:], preferredLanguages: [String] = Locale.preferredLanguages,
                      languageName: (String) -> String = SourceLanguage.displayName(for:)) -> [HonbakoHomeChip] {
        var seen: Set<String> = []
        let browsable = sources.filter {
            $0.providesListings && !excluded.contains($0.key) && seen.insert($0.key).inserted
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
        }
        let sites = Dictionary(grouping: browsable.filter { $0.siteID != nil }) { $0.siteID ?? "" }.filter { _, sources in
            sources.count > 1 && Set(sources.map { $0.languages[0].lowercased() }).count == sources.count
        }
        var counts: [String: Int] = [:]
        for source in browsable { counts[source.name, default: 0] += 1 }
        var placed: Set<String> = []
        return [.library] + browsable.compactMap { source -> HonbakoHomeChip? in
            if let id = source.siteID, let sources = sites[id] {
                guard placed.insert(id).inserted else { return nil }
                let first = HonbakoHomeSite.firstChoice(among: sources.map { $0.languages[0] }, preferred: preferredLanguages) ?? 0
                let languages = sources.map { HonbakoHomeSite.Language(key: $0.key, name: languageName($0.languages[0])) }
                let key = reading[id].flatMap { chosen in languages.first { $0.key == chosen }?.key } ?? sources[first].key
                return .site(.init(id: id, name: source.siteName, languages: languages.sorted {
                    $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }, key: key))
            }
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
