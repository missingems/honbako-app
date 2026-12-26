import SwiftUI

struct BookPrintedFrontCover: View {
    let book: BookPresentation

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let titleSize = Self.titleSize(forWidth: width)
            VStack(spacing: titleSize * 0.5) {
                Text(book.title)
                    .font(.system(size: titleSize, weight: .semibold, design: .serif))
                    .lineLimit(5)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.primary)
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.system(size: max(10, titleSize * 0.72)))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(max(8, width * 0.1))
            .frame(width: width, height: geometry.size.height)
        }
        .background(.background.secondary)
        .accessibilityHidden(true)
    }

    static func titleSize(forWidth width: CGFloat) -> CGFloat {
        min(26, max(12, width * 0.1))
    }
}
