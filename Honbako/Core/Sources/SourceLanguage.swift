import Foundation

enum SourceLanguage {
    static let multi = "multi"

    static func codeShown(for languages: [String]) -> String {
        languages.count == 1 ? languages[0] : multi
    }

    static func order(_ these: [String], _ those: [String]) -> ComparisonResult {
        order(codeShown(for: these), codeShown(for: those))
    }

    static func order(_ this: String, _ that: String) -> ComparisonResult {
        let codes = (normalized(this), normalized(that))
        switch codes {
        case (codes.1, _): return .orderedSame
        case (multi, _): return .orderedAscending
        case (_, multi): return .orderedDescending
        default:
            let names = (displayName(for: codes.0), displayName(for: codes.1))
            let byName = names.0.localizedCaseInsensitiveCompare(names.1)
            return byName == .orderedSame ? codes.0.compare(codes.1) : byName
        }
    }

    static func sorted<Item>(_ items: [Item], by languages: (Item) -> [String], _ name: (Item) -> String) -> [Item] {
        items.sorted { this, that in
            switch order(languages(this), languages(that)) {
            case .orderedSame: name(this).localizedCaseInsensitiveCompare(name(that)) == .orderedAscending
            case let order: order == .orderedAscending
            }
        }
    }

    static func displayName(for code: String) -> String {
        guard code.lowercased() != multi else { return NSLocalizedString("general.severalLanguages") }
        let name = Locale.current.localizedString(forIdentifier: code)
        return name ?? code
    }

    static func normalized(_ code: String) -> String {
        let lowered = code.lowercased()
        if lowered == multi { return multi }
        let identifier = code.replacingOccurrences(of: "-", with: "_")
        if let language = Locale(identifier: identifier).language.languageCode?.identifier, !language.isEmpty {
            return language.lowercased()
        }
        return lowered
    }
}
