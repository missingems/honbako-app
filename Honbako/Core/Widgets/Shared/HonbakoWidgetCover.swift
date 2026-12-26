#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import UIKit
import WidgetKit

struct HonbakoWidgetCover: View {
    let book: HonbakoWidgetSnapshot.Book?
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let url = HonbakoWidgetSnapshot.coverURL(file: book?.coverFile),
                   let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image)
                        .resizable()
                        .widgetAccentedRenderingMode(.fullColor)
                        .scaledToFill()
                } else {
                    plain(width: geometry.size.width)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private func plain(width: CGFloat) -> some View {
        let isTinted = renderingMode != .fullColor
        return ZStack(alignment: .leading) {
            Color(red: 0.95, green: 0.945, blue: 0.93).opacity(isTinted ? 0.2 : 1)
            Text(width < 40 ? "" : book?.title ?? "")
                .font(.system(size: width * 0.14, weight: .semibold))
                .foregroundStyle(Color(white: 0.12))
                .multilineTextAlignment(.center)
                .lineLimit(4).minimumScaleFactor(0.6)
                .padding(width * 0.07)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, width * 0.1)
            Color(white: 0.28).opacity(isTinted ? 0.4 : 1).frame(width: width * 0.1)
        }
    }
}

#endif
