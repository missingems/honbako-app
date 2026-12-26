import Foundation

struct VocabEntry: Hashable, Identifiable {
    let chapterId: ChapterIdentifier, word: String
    var reading, sentence: String?, clozeOffset: Int?, clozeText, localImageId: String?, page: Int?
    var createdDate: Date = .now

    var id: Int { hashValue }
}
