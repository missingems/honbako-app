import NukeUI
import Nuke
import SwiftUI

struct LinkedPicture: View {
    let link: URL?
    let size: CGSize

    @Environment(\.displayScale) private var scale

    var body: some View {
        LazyImage(request: request) { state in
            (state.image ?? Image("MangaPlaceholder")).resizable().scaledToFill()
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private var request: ImageRequest? {
        guard let link, link.scheme != nil else { return nil }
        return ImageRequest(url: link.documentsFile() ?? link, processors: [DownsampleProcessor(width: size.width, scaleFactor: scale)])
    }
}

struct SourceBadge: View {
    let source: String
    let picture: URL?
    let side: CGFloat

    var body: some View {
        Group {
            if let picture {
                LinkedPicture(link: picture, size: CGSize(width: side, height: side))
            } else {
                Image(drawing).resizable().scaledToFill()
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side / 5))
        .overlay { RoundedRectangle(cornerRadius: side / 5).strokeBorder(.primary.opacity(0.12)) }
    }

    private var drawing: String {
        source == FilesSource.key ? "local" : OwnServer(source: source)?.rawValue ?? "MangaPlaceholder"
    }
}
