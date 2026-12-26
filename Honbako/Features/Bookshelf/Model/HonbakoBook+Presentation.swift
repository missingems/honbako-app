import SwiftUI

extension HonbakoBook {
    var editionLabel: String { "Local edition" }

    var presentationID: String { "\(manga.sourceKey):\(manga.key)" }

    var presentation: BookPresentation {
        let index = title.utf8.reduce(0) { ($0 + Int($1)) % HonbakoTheme.accents.count }
        return BookPresentation(
            id: presentationID, title: title,
            author: author ?? "", coverURL: coverURL,
            blurb: blurb ?? "", chapterLabel: chapterLabel,
            pageLabel: pageLabel, progress: progress, accentColor: HonbakoTheme.accents[index]
        )
    }
}
