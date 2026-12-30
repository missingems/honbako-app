import HonbakoKit
import CoreGraphics
import Foundation

enum HonbakoSeriesVolumes {
    static let minimumVolumes = 2

    static func opensVolumes(sourceKey: String, volumeCount: Int, itemsAreChapters: Bool?) -> Bool {
        volumeCount >= minimumVolumes && itemsAreChapters != true && keepsVolumes(sourceKey: sourceKey)
    }

    static func keepsVolumes(sourceKey: String, defaults: UserDefaults = .standard) -> Bool {
        if sourceKey.hasPrefix(KomgaSource.sourceKeyPrefix) { return !defaults.bool(forKey: "\(sourceKey).useChapters") }
        return sourceKey == FilesSource.key || sourceKey.hasPrefix(KavitaSource.sourceKeyPrefix)
    }

    static func isChapter(number: Double?, volume: Double?, title: String?, sourceKey: String) -> Bool {
        if let number, volume == nil || (number != volume && sourceKey.hasPrefix(KavitaSource.sourceKeyPrefix)) { return true }
        return title.map { BookName($0).isChapter } ?? false
    }

    static func areChapters(_ chapters: [HonbakoKit.Chapter], sourceKey: String) -> Bool {
        chapters.count {
            isChapter(number: $0.chapterNumber.map(Double.init), volume: $0.volumeNumber.map(Double.init), title: $0.title, sourceKey: sourceKey)
        } * 2 > chapters.count
    }

    static func ascending(_ volumes: [HonbakoChapterSnapshot]) -> [HonbakoChapterSnapshot] {
        ascending(volumes, chapter: \.chapter)
    }

    static func ascending<Item>(_ items: [Item], chapter: (Item) -> HonbakoKit.Chapter) -> [Item] {
        let stored = Array(items.reversed().enumerated())
        return stored.sorted { lhs, rhs in
            let left = sortKey(chapter(lhs.element))
            let right = sortKey(chapter(rhs.element))
            switch (left, right) {
            case let (left?, right?) where left != right:
                return left.volume == right.volume ? left.chapter < right.chapter : left.volume < right.volume
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    private static func sortKey(_ chapter: HonbakoKit.Chapter) -> (volume: Float, chapter: Float)? {
        guard chapter.volumeNumber != nil || chapter.chapterNumber != nil else { return nil }
        return (chapter.volumeNumber ?? .greatestFiniteMagnitude, chapter.chapterNumber ?? -1)
    }

    static func title(for chapter: HonbakoKit.Chapter) -> String {
        if chapter.chapterNumber == nil, let count = chapter.volumeNumber, let title = chapter.title, BookName(title).isChapter {
            return String(localized: "Ch. \(number(count))")
        }
        let volume = chapter.volumeNumber.map { String(localized: "Vol. \(number($0))") }
        let number = chapter.chapterNumber.flatMap { $0 == chapter.volumeNumber ? nil : String(localized: "Ch. \(number($0))") }
        switch (volume, number) {
        case let (volume?, number?): return "\(volume) · \(number)"
        case let (volume?, nil): return volume
        case let (nil, number?): return number
        default:
            if let title = chapter.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
            return String(localized: "Volume")
        }
    }

    static func numeral(for chapter: HonbakoKit.Chapter) -> String? {
        (chapter.volumeNumber ?? chapter.chapterNumber).map(number)
    }

    static func detail(for volume: HonbakoChapterSnapshot, pageCount: Int?) -> String? {
        let total = volume.totalPages ?? pageCount
        if volume.completed { return String(localized: "Chapter Read") }
        if let page = volume.currentPage, page > 0 {
            if let total, total > 0 { return String(localized: "p. \(page) of \(total)") }
            return String(localized: "p. \(page)")
        }
        if total == 1 { return String(localized: "1 page") }
        if let total, total > 0 { return String(localized: "\(total) pages") }
        return nil
    }

    static func progress(for volume: HonbakoChapterSnapshot, pageCount: Int?) -> Double? {
        guard !volume.completed, let page = volume.currentPage, page > 0,
              let total = volume.totalPages ?? pageCount, total > 0 else { return nil }
        return min(1, max(0, Double(page) / Double(total)))
    }

    private static func number(_ value: Float) -> String {
        String(format: "%g", Double(value))
    }
}

extension HonbakoBook {
    init(manga: HonbakoKit.Manga, reading chapter: HonbakoKit.Chapter, of chapters: [HonbakoKit.Chapter]) {
        let areChapters = !HonbakoSeriesVolumes.keepsVolumes(sourceKey: manga.sourceKey)
            || HonbakoSeriesVolumes.areChapters(chapters, sourceKey: manga.sourceKey)
        self.init(manga: manga, volumeCount: chapters.count, itemsAreChapters: areChapters, lastReadChapter: chapter)
    }

    var opensVolumes: Bool {
        HonbakoSeriesVolumes.opensVolumes(sourceKey: sourceKey, volumeCount: volumeCount, itemsAreChapters: itemsAreChapters)
    }

    var unreadBadgeCount: Int? {
        unreadChapterCount > 0 && volumeCount > 1 ? unreadChapterCount : nil
    }
}

struct HonbakoVolumeGridLayout: Equatable {
    struct Column: Equatable {
        let width: CGFloat
        let spacing: CGFloat
    }

    static let margin: CGFloat = 16
    static let gutter: CGFloat = 12
    static let rowSpacing: CGFloat = 22
    static let topMargin: CGFloat = 22
    static let minimumCell: CGFloat = 138
    static let accessibilityMinimumCell: CGFloat = 276
    let columns: [Column]
    let isSplit: Bool
    let labelsWrap: Bool

    init(width: CGFloat, accessibilitySize: Bool = false, hasFold: Bool = false, fold: ClosedRange<CGFloat>? = nil) {
        labelsWrap = accessibilitySize
        let content = max(1, width - Self.margin * 2)
        var count = accessibilitySize
            ? max(1, Int((content + Self.gutter) / (Self.accessibilityMinimumCell + Self.gutter)))
            : max(2, Int((content + Self.gutter) / (Self.minimumCell + Self.gutter)))
        if hasFold || fold != nil, count.isMultiple(of: 2) == false { count += 1 }
        if let fold, fold.lowerBound > Self.margin * 2, fold.upperBound < width - Self.margin * 2 {
            let left = fold.lowerBound - Self.margin * 2, right = width - fold.upperBound - Self.margin * 2
            let hinge = fold.upperBound - fold.lowerBound + Self.margin * 2
            let sides = Self.sides(left: left, right: right, perSide: count / 2)
            func page(_ count: Int, after: CGFloat) -> [Column] {
                (0..<count).map { Column(width: sides.cell, spacing: $0 == count - 1 ? after : Self.gutter) }
            }
            let leftRoom = left - Self.span(sides.left, sides.cell), rightRoom = right - Self.span(sides.right, sides.cell)
            isSplit = true
            columns = page(sides.left, after: leftRoom + hinge + rightRoom / 2) + page(sides.right, after: 0)
        } else {
            isSplit = false
            columns = Self.even(width: content, count: count)
        }
    }

    func screenful(height: CGFloat) -> Int {
        let row = (columns.first?.width ?? 1) / CGFloat(HonbakoGridBookPose.coverAspect) + 60 + Self.rowSpacing
        return columns.count * max(1, Int((height / row).rounded(.up)))
    }

    private static func sides(left: CGFloat, right: CGFloat, perSide: Int) -> (left: Int, right: Int, cell: CGFloat) {
        let wide = cell(width: max(left, right), count: perSide), narrow = cell(width: min(left, right), count: perSide)
        guard perSide > 1, narrow < wide * 0.92 else { return (perSide, perSide, narrow) }
        let fewer = max(1, Int((min(left, right) + gutter) / (wide + gutter)))
        return left < right ? (fewer, perSide, wide) : (perSide, fewer, wide)
    }

    private static func span(_ count: Int, _ cell: CGFloat) -> CGFloat { cell * CGFloat(count) + gutter * CGFloat(count - 1) }

    private static func cell(width: CGFloat, count: Int) -> CGFloat {
        max(1, (width - gutter * CGFloat(count - 1)) / CGFloat(count))
    }

    private static func even(width: CGFloat, count: Int) -> [Column] {
        let count = max(1, count)
        let cell = cell(width: width, count: count)
        return (0..<count).map { Column(width: cell, spacing: $0 == count - 1 ? 0 : gutter) }
    }
}
