import SwiftUI

struct HonbakoGridBookRepresentable: UIViewRepresentable {
    let book: HonbakoBook
    let anchor: HonbakoBookSourceAnchor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> HonbakoGridBookView {
        let view = HonbakoGridBookView(frame: .zero)
        anchor.view = view
        view.configure(book: book, dynamicTypeSize: dynamicTypeSize, colorScheme: colorScheme)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HonbakoGridBookView, context: Context) -> CGSize? {
        let offeredWidth = proposal.width.flatMap { $0.isFinite ? max(1, $0) : nil }
        let offeredHeight = proposal.height.flatMap { $0.isFinite ? max(1, $0) : nil }
        if let width = offeredWidth, let height = offeredHeight {
            return CGSize(width: width, height: height)
        }
        let width = offeredWidth ?? ((offeredHeight ?? 200) * CGFloat(HonbakoGridBookPose.coverAspect))
        let height = width / CGFloat(HonbakoGridBookPose.coverAspect)
        guard width.isFinite, height.isFinite else {
            return CGSize(width: 200 * CGFloat(HonbakoGridBookPose.coverAspect), height: 200)
        }
        return CGSize(width: width, height: height)
    }

    func updateUIView(_ view: HonbakoGridBookView, context: Context) {
        anchor.view = view
        view.configure(book: book, dynamicTypeSize: dynamicTypeSize, colorScheme: colorScheme)
    }
}
