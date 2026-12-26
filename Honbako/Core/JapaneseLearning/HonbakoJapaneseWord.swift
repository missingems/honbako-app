import Foundation

struct HonbakoJapaneseWord: Identifiable, Equatable, Sendable {
    let id: Int
    let text: String
    let reading: String?
    let romaji: String?
    let readingIsEstimated: Bool
    let range: NSRange
}
