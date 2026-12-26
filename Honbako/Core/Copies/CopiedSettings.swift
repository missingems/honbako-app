import Foundation

enum CopiedSettings {
    static let groups = [
        "Appearance", "AutomaticBackups", "Browse", "Dictionary", "Downloads", "General", "History", "Library",
        "Logs", "Manga", "Reader", "Search", "Token", "Tracker", "Tracking"
    ]
    private static let staying: Set = ["Browse.sourceLists", "General.icloudSync"]
    private static let telling = ["login", "password", "token", "auth", "cookie"]

    static func belongs(_ key: String, sources: some Sequence<String>) -> Bool {
        guard !staying.contains(key) else { return false }
        return groups.contains { key.hasPrefix($0 + ".") } || sources.contains { key == $0 || key.hasPrefix($0 + ".") }
    }

    static func taken(from defaults: UserDefaults = .standard, sources: [String]) -> LibraryCopy.Row {
        defaults.dictionaryRepresentation().filter { key, value in
            belongs(key, sources: sources) && !HonbakoSecrets.isSecret(key)
                && !telling.contains(where: key.lowercased().contains) && isKept(value)
        }
    }

    @MainActor
    static func put(_ settings: LibraryCopy.Row, sources: Set<String>, into defaults: UserDefaults = .standard) {
        for (key, copied) in settings where belongs(key, sources: sources) {
            let value = unwrapped(copied)
            if HonbakoSecrets.isSecret(key) {
                HonbakoSecrets.adopt(value, forKey: key, defaults: defaults)
            } else if isKept(value) {
                defaults.set(value, forKey: key)
            }
        }
    }

    private static func isKept(_ value: Any) -> Bool {
        PropertyListSerialization.propertyList(value, isValidFor: .binary)
    }

    private static func unwrapped(_ value: Any) -> Any {
        guard let object = value as? [String: Any], object.count == 1, let only = object.first, only.key.hasSuffix("Data") else { return value }
        return CopiedValue.bytes(only.value) ?? value
    }
}
