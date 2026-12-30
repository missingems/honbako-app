#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import ImageIO
import SwiftUI
import UIKit
import WidgetKit

struct HonbakoWidgetCover: View {
    let book: HonbakoWidgetSnapshot.Book?
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let url = HonbakoWidgetSnapshot.coverURL(file: book?.coverFile),
                   let image = Self.image(at: url, height: geometry.size.height * displayScale) {
                    Image(decorative: image, scale: displayScale)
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

    private static func image(at url: URL, height: CGFloat) -> CGImage? {
        guard height > 0, let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(height.rounded(.up))
        ] as CFDictionary)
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
