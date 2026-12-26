import Foundation

struct HonbakoShowcaseItem: Identifiable, Equatable {
    enum Media: Equatable {
        case screenshot(String)
        case symbol
    }

    let id: String
    let title: String
    let summary: String
    var story = ""
    let symbol: String
    let hue: Double
    var media: Media = .symbol
    var needsPro = false

    var pageText: String { story.isEmpty ? summary : story }

    static let hues: [Double] = [0.08, 0.03, 0.13, 0.27, 0.5, 0.6, 0.78]

    static func hue(_ index: Int) -> Double { hues[((index % hues.count) + hues.count) % hues.count] }

    static func position(of id: String?, in items: [HonbakoShowcaseItem]) -> String? {
        guard items.count > 1, let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return String(localized: "\(index + 1) of \(items.count)")
    }
}
