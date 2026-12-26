import MarkdownUI
import SafariServices
import SwiftUI

struct MarkdownView: View {
    let text: String
    let style: ReaderTextStyle

    @State private var webPage: WebLink?

    init(_ text: String, style: ReaderTextStyle = ReaderTextStyle()) {
        self.text = text
        self.style = style
    }

    var body: some View {
        Markdown(text)
            .markdownTheme(style.markdownTheme)
            .markdownImageProvider(PageImages())
            .environment(\.openURL, OpenURLAction(handler: follow))
            .padding(.horizontal, style.margin)
            .padding(.vertical)
            .fullScreenCover(item: $webPage) { SafariPage(link: $0).ignoresSafeArea() }
    }

    private func follow(_ link: URL) -> OpenURLAction.Result {
        if ["http", "https"].contains(link.scheme) { webPage = WebLink(url: link) }
        return .handled
    }

    private struct WebLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct SafariPage: UIViewControllerRepresentable {
        let link: WebLink

        func makeUIViewController(context _: Context) -> SFSafariViewController { SFSafariViewController(url: link.url) }
        func updateUIViewController(_: SFSafariViewController, context _: Context) {}
    }

    private struct PageImages: ImageProvider {
        @ViewBuilder func makeImage(url: URL?) -> some View {
            switch url {
            case .some(let file) where file.isFileURL:
                UIImage(contentsOfFile: file.path).map { Image(uiImage: $0).resizable().scaledToFit() }
            default: DefaultImageProvider.default.makeImage(url: url)
            }
        }
    }
}
