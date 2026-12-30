import HonbakoKit
import UIKit

struct ChapterPage: Hashable {
    let sourceKey: String
    let chapterKey: String
    var index: Int
    var content: HonbakoKit.Page.Leaf
    struct Half: Hashable {
        let picture: UIImage, isRight: Bool
    }
    var half: Half?

    var key: String { "\(chapterKey)|\(index)" }

    var pictureKey: String {
        let file = switch content {
        case .at(let url, _): url.absoluteString
        case .packed(let path, let archive): "\(archive.absoluteString)|\(path)"
        case .drawn(let picture): "\(ObjectIdentifier(picture).hashValue)"
        case .written: ""
        }
        return "\(sourceKey)|\(key)|\(file)" + (half.map { $0.isRight ? "|right" : "|left" } ?? "")
    }

    var isWriting: Bool {
        switch content {
        case .written: true
        case .packed(let path, _): path.lowercased().hasSuffix(".txt")
        case .at, .drawn: false
        }
    }

    var shown: HonbakoKit.Page.Leaf { half.map { .drawn($0.picture) } ?? content }

    var picture: UIImage? {
        if case .drawn(let picture) = shown { picture } else { nil }
    }

    var fileName: String? {
        switch content {
        case .at(let url, _): url.absoluteString
        case .packed(let path, _): path
        case .drawn, .written: nil
        }
    }

    var isRemote: Bool {
        if case .at(let url, _) = content { !url.isFileURL } else { false }
    }
}

extension ReaderTemporaryPageStore {
    func whereabouts(of page: ChapterPage) -> (url: URL, context: PageContext?)? {
        switch page.content {
        case .at(let url, let context): (url, context)
        case .packed(let path, let archive) where !page.isWriting:
            storeArchiveEntry(from: archive, path: path).map { ($0, nil) }
        case .packed, .drawn, .written: nil
        }
    }
}
