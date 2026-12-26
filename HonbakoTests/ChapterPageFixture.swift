@testable import Honbako
import HonbakoKit
import UIKit

extension ChapterPage {
    init(sourceId: String, chapterId: String, index: Int = 0, imageURL: String? = nil, image: UIImage? = nil,
         text: String? = nil, zipURL: String? = nil) {
        let content: HonbakoKit.Page.Leaf
        if let image {
            content = .drawn(image)
        } else if let zipURL, let archive = URL(string: zipURL), let imageURL {
            content = .packed(imageURL, in: archive)
        } else if let url = imageURL.flatMap(URL.init(string:)) {
            content = .at(url)
        } else if let text {
            content = .written(text)
        } else {
            content = .packed("no-such-page.png", in: URL(fileURLWithPath: "/no-such-archive.cbz"))
        }
        self.init(sourceKey: sourceId, chapterKey: chapterId, index: index, content: content)
    }

    var imageURL: String? { fileName }
    var image: UIImage? { picture }
    var text: String? { if case .written(let writing) = content { writing } else { nil } }
}
