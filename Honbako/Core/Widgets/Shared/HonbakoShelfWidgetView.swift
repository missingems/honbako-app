#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import Accelerate
import SwiftUI
import WidgetKit

struct HonbakoShelfWidgetView: View {
    let snapshot: HonbakoWidgetSnapshot
    var large = false

    private static let across = 4
    private static let gap: CGFloat = 8

    private var rows: Int { large ? 3 : 1 }
    private var books: [HonbakoWidgetSnapshot.Book] { Array((snapshot.shelf ?? []).prefix(rows * Self.across)) }

    var body: some View {
        if books.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HonbakoWidgetName(name: "Library")
                Spacer(minLength: 0)
                Text("No books yet.").font(.headline)
                Text("Books you add to your library stand here.").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .widgetURL(URL(string: "honbako://widget/library"))
        } else {
            VStack(alignment: .leading, spacing: Self.gap) {
                if !large { HonbakoWidgetName(name: "Library", style: .primary) }
                ForEach(0..<rows, id: \.self) { shelf($0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .widgetURL(URL(string: "honbako://widget/library"))
        }
    }

    private func shelf(_ row: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<Self.across, id: \.self) { column in
                if column > 0 { Spacer(minLength: Self.gap) }
                let place = row * Self.across + column
                if books.indices.contains(place) {
                    link(to: books[place])
                } else {
                    Color.clear.aspectRatio(2 / 3, contentMode: .fit).accessibilityHidden(true)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func link(to book: HonbakoWidgetSnapshot.Book) -> some View {
        Link(destination: book.resumeURL ?? URL(string: "honbako://widget/library")!) {
            HonbakoWidgetCover(book: book)
                .overlay(alignment: .bottomTrailing) {
                    if book.updateCount > 0 { HonbakoWidgetCount(count: book.updateCount) }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isLink)
        .accessibilityLabel(book.title)
        .accessibilityValue(news(of: book))
    }

    private func news(of book: HonbakoWidgetSnapshot.Book) -> String {
        switch book.updateCount {
        case ...0: ""
        case 1: String(localized: "1 new chapter")
        default: String(localized: "\(book.updateCount) new chapters")
        }
    }
}

struct HonbakoShelfBackdrop: View {
    let snapshot: HonbakoWidgetSnapshot
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            if let blur = Self.blur(of: snapshot.shelf ?? []) {
                Color.clear.overlay { Image(decorative: blur, scale: 1).resizable().interpolation(.high) }
                    .overlay(Color(uiColor: .systemBackground).opacity(colorScheme == .dark ? 0.64 : 0.6))
            }
        }
        .accessibilityHidden(true)
    }

    private static func blur(of books: [HonbakoWidgetSnapshot.Book]) -> CGImage? {
        let covers = books.prefix(4).compactMap { book in
            HonbakoWidgetSnapshot.coverURL(file: book.coverFile).flatMap { HonbakoWidgetCover.image(at: $0, height: 48) }
        }
        return blur(of: covers)
    }

    static func blur(of covers: [CGImage]) -> CGImage? {
        let side = 96
        guard !covers.isEmpty, let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue), let pixels = context.data else { return nil }
        let width = CGFloat(side) / CGFloat(covers.count)
        for (index, cover) in covers.enumerated() {
            context.draw(cover, in: CGRect(x: CGFloat(index) * width, y: 0, width: width, height: CGFloat(side)))
        }
        guard let spare = malloc(side * side * 4) else { return nil }
        defer { free(spare) }
        var image = vImage_Buffer(data: pixels, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side * 4)
        var other = vImage_Buffer(data: spare, height: image.height, width: image.width, rowBytes: side * 4)
        let box: UInt32 = 41, edges = vImage_Flags(kvImageEdgeExtend)
        for _ in 0..<2 {
            vImageBoxConvolve_ARGB8888(&image, &other, nil, 0, 0, box, box, nil, edges)
            vImageBoxConvolve_ARGB8888(&other, &image, nil, 0, 0, box, box, nil, edges)
        }
        return context.makeImage()
    }
}

private struct HonbakoWidgetCount: View {
    let count: Int
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let number = Text(count, format: .number).font(.system(size: 11, weight: .bold)).monospacedDigit()
            .padding(.horizontal, 5).padding(.vertical, 2)
        Group {
            if renderingMode == .fullColor {
                number.foregroundStyle(.white).background(Color(red: 0.68, green: 0.13, blue: 0.21), in: .capsule)
            } else {
                number.hidden().background(.white, in: .capsule).overlay { number.blendMode(.destinationOut) }.compositingGroup()
            }
        }
        .padding(3)
        .accessibilityHidden(true)
    }
}

#endif
