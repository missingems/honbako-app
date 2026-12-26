import CoreGraphics

struct HonbakoJapaneseWordRegion: Identifiable, Equatable, Sendable {
    var id: Int { word.id }
    let word: HonbakoJapaneseWord
    let boundingBox: CGRect?
}
