import CoreGraphics

struct HonbakoJapaneseCharacterRegion: Identifiable, Equatable, Sendable {
    var id: Int { character.id }
    let character: HonbakoJapaneseCharacterReading
    let boundingBox: CGRect?
    let ink: HonbakoJapaneseInk
}

struct HonbakoJapaneseInk: Equatable, Sendable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    static let black = Self(red: 0, green: 0, blue: 0)
    static let white = Self(red: 255, green: 255, blue: 255)

    private var lightness: Double { 0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue) }
    private var isColored: Bool { Int(max(red, green, blue)) - Int(min(red, green, blue)) > 60 }

    static func shared(by letters: [Self]) -> Self {
        guard !letters.isEmpty else { return .black }
        let sorted = letters.sorted { $0.lightness < $1.lightness }
        let colored = sorted.filter(\.isColored)
        if colored.count * 2 > sorted.count { return colored[colored.count / 2] }
        return letters.filter { $0.lightness < 128 }.count * 2 >= letters.count ? .black : .white
    }
}
