import HonbakoKit
import Foundation

@MainActor
struct HonbakoPageCoachingCapture {
    let page: ChapterPage
    let source: HonbakoKit.Source?
    let sourceId: String
    let mangaId: String
    let title: String
    let chapterId: String
    let chapterTitle: String
    let chapterNumber: Double?
    let canonicalPage: Int
    let totalPages: Int?
    let lastVisiblePage: Int?
}
