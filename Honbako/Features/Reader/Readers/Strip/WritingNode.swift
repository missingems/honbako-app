import AsyncDisplayKit
import SwiftUI

final class WritingNode: ASDisplayNode {
    private(set) var writing = ""
    private var host: UIHostingController<MarkdownView>?

    override init() {
        super.init()
        backgroundColor = .systemBackground
        setViewBlock { [unowned self] in
            let host = UIHostingController(rootView: MarkdownView(writing))
            (host.safeAreaRegions, host.sizingOptions) = ([], [])
            host.view.backgroundColor = .systemBackground
            self.host = host
            return host.view
        }
    }

    @MainActor func show(_ writing: String) {
        self.writing = writing
        host?.rootView = MarkdownView(writing)
    }

    @MainActor func height(atWidth width: CGFloat) -> CGFloat? {
        _ = view
        guard width > 0, let host else { return nil }
        let height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return height > 0 && height.isFinite ? height.rounded(.up) : nil
    }
}
