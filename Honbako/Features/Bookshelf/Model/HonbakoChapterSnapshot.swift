import HonbakoKit
import Foundation

struct HonbakoChapterSnapshot: Identifiable, Hashable, Sendable {
    let id: ChapterIdentifier
    let chapter: HonbakoKit.Chapter
    let completed: Bool
    let currentPage: Int?
    let totalPages: Int?
    let isCurrent: Bool
    let canRead: Bool

    var title: String {
        if let number = chapter.chapterNumber {
            return String(localized: "Chapter \(String(format: "%g", Double(number)))")
        }
        if let title = chapter.title, !title.isEmpty { return title }
        if let number = chapter.volumeNumber {
            return String(localized: "Volume \(String(format: "%g", Double(number)))")
        }
        return String(localized: "Chapter")
    }

    var subtitle: String? {
        let title = chapter.title.flatMap { $0.isEmpty || $0 == self.title ? nil : $0 }
        let groups = chapter.scanlators?.filter { !$0.isEmpty }.joined(separator: ", ")
        let parts = [title, groups].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var progressLabel: String {
        if completed { return String(localized: "Chapter Read") }
        if let currentPage, currentPage > 0 {
            if let totalPages, totalPages > 0 {
                return String(localized: "Page \(currentPage) of \(totalPages)")
            }
            return String(localized: "Page \(currentPage)")
        }
        return isCurrent ? String(localized: "Next to read") : String(localized: "Unread")
    }

    var progressFraction: Double? {
        guard !completed, let currentPage, let totalPages,
              currentPage > 0, totalPages > 0 else { return nil }
        return min(1, max(0, Double(currentPage) / Double(totalPages)))
    }
}
