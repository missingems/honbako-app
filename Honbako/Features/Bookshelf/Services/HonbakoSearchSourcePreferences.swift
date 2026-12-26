import Foundation

enum HonbakoSearchSourcePreferences {
    static func fingerprint(sourceKey: String, in settings: [String: Any] = UserDefaults.standard.dictionaryRepresentation()) -> Int {
        let values = settings.filter { $0.key.hasPrefix(sourceKey + ".") }
        let ordered: [[Any]] = values.sorted { $0.key < $1.key }.map { [$0.key, $0.value] }
        return (try? PropertyListSerialization.data(fromPropertyList: ordered, format: .binary, options: 0))?.hashValue ?? 0
    }
}
