import Foundation
import HonbakoKit

struct ChapterOrder: Equatable, Sendable {
    enum Way: Int, Sendable { case source, number, date }

    var way = Way.source, isAscending = false

    init(_ way: Way = .source, isAscending: Bool = false) { (self.way, self.isAscending) = (way, isAscending) }

    init(saved: some BinaryInteger) {
        let bits = Int(saved)
        self.init(Way(rawValue: bits / 2 % 8) ?? .source, isAscending: !bits.isMultiple(of: 2))
    }

    var saved: Int { way.rawValue * 2 + (isAscending ? 1 : 0) }

    func sorted(_ chapters: [HonbakoKit.Chapter]) -> [HonbakoKit.Chapter] {
        switch way {
        case .source: isAscending ? chapters.reversed() : chapters
        case .number: sorted(chapters) { $0.chapterNumber ?? -1 }
        case .date: sorted(chapters) { $0.dateUploaded ?? .distantPast }
        }
    }

    private func sorted<Value: Comparable>(_ chapters: [HonbakoKit.Chapter], by value: (HonbakoKit.Chapter) -> Value) -> [HonbakoKit.Chapter] {
        chapters.sorted { isAscending ? value($0) < value($1) : value($0) > value($1) }
    }
}
