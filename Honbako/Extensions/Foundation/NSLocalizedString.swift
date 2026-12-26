import Foundation

private enum LocalizationFallback {
    static let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
}

func NSLocalizedString(_ key: String, tableName _: String? = nil, bundle _: Bundle = .main,
                       value _: String = "", comment: String = "") -> String {
    let localized = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    guard localized == key else { return localized }
    guard let english = LocalizationFallback.english else { return key }
    let fallback = english.localizedString(forKey: key, value: nil, table: nil)
    return fallback == key && !comment.isEmpty ? comment : fallback
}
