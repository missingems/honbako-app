import Foundation

enum HonbakoJapaneseLanguageEligibility {
    static func allows(chapterLanguage: String?, sourceLanguages: [String]) -> Bool {
        if let chapterLanguage, !chapterLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return isJapanese(chapterLanguage)
        }
        return !sourceLanguages.isEmpty && sourceLanguages.allSatisfy(isJapanese)
    }

    private static func isJapanese(_ value: String) -> Bool {
        let code = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").lowercased()
        let parts = code.split(separator: "-", omittingEmptySubsequences: false)
        guard let first = parts.first, first == "ja" || first == "jpn" else { return false }
        return parts.allSatisfy { part in
            (1...8).contains(part.count) && part.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0)
            }
        }
    }
}
