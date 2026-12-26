import Foundation

enum SourceKey {
    static func isSuwayomiServer(_ key: String) -> Bool {
        key.hasPrefix(SuwayomiSource.sourceKeyPrefix + ".") && !key.contains(".src.")
    }

    static func isExtension(_ key: String) -> Bool {
        if SuwayomiExtensionSources.isExtensionKey(key) { return true }
        #if HONBAKO_JAVA_EXTENSIONS
        return JavaExtensionSources.isJavaKey(key)
        #else
        return false
        #endif
    }

    static func free(_ prefix: String, named name: String, besides taken: Set<String>) -> String {
        let plain = prefix + "." + name.lowercased().replacing(" ", with: "-")
        guard taken.contains(plain) else { return plain }
        return (1...).lazy.map { "\(plain)-\($0)" }.first { !taken.contains($0) }!
    }

    static func forgetSettings(of key: String) {
        let defaults = UserDefaults.standard
        defaults.dictionaryRepresentation().keys.filter { $0 == key || $0.hasPrefix(key + ".") }.forEach(defaults.removeObject)
        HonbakoSecrets.removeAll(prefix: key)
    }
}
