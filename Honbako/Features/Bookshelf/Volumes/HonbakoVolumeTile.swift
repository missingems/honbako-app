import HonbakoKit
import SwiftUI
import UIKit

extension HonbakoVolumeGridLayout {
    @MainActor init(geometry: GeometryProxy, accessibilitySize: Bool) {
        var hasFold = false
        var fold: ClosedRange<CGFloat>?
        if #available(iOS 27.1, *) {
            let divisions = geometry.reservedRegions(kind: .division, options: .includeInactive, layoutDirectionBehavior: .fixed)
                .filter { $0.frame.height >= geometry.size.height * 0.5 }
            hasFold = !divisions.isEmpty
            fold = divisions.first { $0.isActive && $0.frame.width > 0 }.map { $0.frame.minX...$0.frame.maxX }
        }
        self.init(width: geometry.size.width, accessibilitySize: accessibilitySize, hasFold: hasFold, fold: fold)
    }

    var gridItems: [GridItem] {
        columns.map { GridItem(.fixed($0.width), spacing: $0.spacing, alignment: labelsWrap ? .top : .bottom) }
    }
}

@MainActor
final class HonbakoVolumeAnchors {
    private var anchors: [String: HonbakoBookSourceAnchor] = [:]

    func anchor(for key: String) -> HonbakoBookSourceAnchor {
        if let anchor = anchors[key] { return anchor }
        let anchor = HonbakoBookSourceAnchor()
        anchors[key] = anchor
        return anchor
    }

    func source(for key: String) -> HonbakoBookTransitionSource? {
        let anchor = anchor(for: key)
        return anchor.view.flatMap { HonbakoBookTransitionSource.capture($0, replacementView: { anchor.view }) }
    }

    func frames(for keys: [String], in container: UIView, waitingForLayout: Bool,
                layout: () -> Void) async -> [String: CGRect] {
        layout()
        if waitingForLayout, let first = keys.first {
            for _ in 0..<12 where anchor(for: first).view?.window == nil {
                try? await Task.sleep(for: .milliseconds(16))
            }
            try? await Task.sleep(for: .milliseconds(16))
            layout()
        }
        var frames: [String: CGRect] = [:]
        for key in keys {
            guard let tile = anchor(for: key).view, tile.window != nil, !tile.bounds.isEmpty else { continue }
            let frame = tile.convert(tile.bounds, to: container)
            if container.bounds.intersects(frame) { frames[key] = frame }
        }
        return frames
    }
}

struct HonbakoVolumeTile: View, Equatable {
    let volume: HonbakoChapterSnapshot
    let manga: HonbakoKit.Manga
    let artwork: HonbakoVolumeArtwork?
    let seriesCover: UIImage?
    let isLifted: Bool
    let anchor: HonbakoBookSourceAnchor
    let action: (HonbakoBookTransitionSource?) -> Void

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.isLifted == other.isLifted && one.artwork?.image === other.artwork?.image
            && one.artwork?.pageCount == other.artwork?.pageCount && one.seriesCover === other.seriesCover && one.volume == other.volume
    }

    private var title: String { HonbakoSeriesVolumes.title(for: volume.chapter) }
    private var detail: String? { HonbakoSeriesVolumes.detail(for: volume, pageCount: artwork?.pageCount) }
    private var progress: Double? { HonbakoSeriesVolumes.progress(for: volume, pageCount: artwork?.pageCount) }
    private var cover: UIImage? {
        if let image = artwork?.image { return image }
        return HonbakoVolumeFallbackCover.image(series: seriesCover, seriesID: volume.id.mangaIdentifier,
                                                numeral: HonbakoSeriesVolumes.numeral(for: volume.chapter))
    }

    var body: some View {
        Button {
            let source = anchor.view.flatMap { HonbakoBookTransitionSource.capture($0, replacementView: { anchor.view }) }
            action(source)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                book
                labels
            }
            .opacity(volume.canRead ? 1 : 0.55)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .disabled(!volume.canRead)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
        .accessibilityValue(detail ?? "")
        .accessibilityHint(HonbakoSeriesVolumes.areChapters([volume.chapter], sourceKey: manga.sourceKey)
            ? String(localized: "Open chapter") : String(localized: "Open volume"))
        .accessibilityIdentifier("Honbako.Volumes.Volume.\(volume.chapter.key)")
    }

    private var book: some View {
        HonbakoVolumeCoverRepresentable(image: cover, anchor: anchor)
            .aspectRatio(CGFloat(HonbakoGridBookPose.coverAspect), contentMode: .fit)
            .overlay(alignment: .topTrailing) { marker }
            .honbakoPrintedBook(manga: manga)
            .opacity(isLifted ? 0 : 1)
            .animation(nil, value: isLifted)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let progress {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
            }
            Text(detail ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var marker: some View {
        if volume.completed {
            Image(systemName: "checkmark.circle.fill")
                .font(.body)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.55))
                .padding(6)
        } else if !volume.canRead {
            Image(systemName: "lock.fill").font(.caption).padding(6).background(.regularMaterial, in: .circle).padding(5)
        }
    }
}

struct HonbakoVolumeCoverRepresentable: UIViewRepresentable {
    let image: UIImage?
    let anchor: HonbakoBookSourceAnchor

    func makeUIView(context: Context) -> HonbakoVolumeCoverView {
        let view = HonbakoVolumeCoverView(frame: .zero)
        anchor.view = view
        view.show(image, animated: false)
        return view
    }

    func updateUIView(_ view: HonbakoVolumeCoverView, context: Context) {
        anchor.view = view
        view.show(image, animated: true)
    }
}

final class HonbakoVolumeCoverView: UIImageView, HonbakoGridBookArtworkProviding {
    var coverArtwork: UIImage? { image }
    let bookPose = HonbakoGridBookPose(seed: 0)
    var renderedBookPose: HonbakoGridBookPose? { nil }
    private var isLifted = false
    private var pending: UIImage??

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        backgroundColor = .secondarySystemFill
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityIdentifier = "Honbako.Volumes.Cover"
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    func show(_ cover: UIImage?, animated: Bool) {
        guard !isLifted else { pending = .some(cover); return }
        guard image !== cover else { return }
        if animated, image != nil, cover != nil, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.2, options: .transitionCrossDissolve) { self.image = cover }
        } else {
            image = cover
        }
    }

    func beginBookTransition() { isLifted = true }

    func endBookTransition() {
        isLifted = false
        if let pending { self.pending = nil; image = pending }
    }
}

@MainActor
enum HonbakoVolumeFallbackCover {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(series: UIImage?, seriesID: MangaIdentifier, numeral: String?) -> UIImage? {
        guard series != nil || numeral != nil else { return nil }
        let print = series.map { "\(seriesID.sourceKey)|\(seriesID.mangaKey)|\(Int($0.size.width))x\(Int($0.size.height))" } ?? "plain"
        let key = "\(print)|\(numeral ?? "")" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let size = CGSize(width: 300, height: 300 / CGFloat(HonbakoGridBookPose.coverAspect))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let bounds = CGRect(origin: .zero, size: size)
            if let series {
                let scale = max(size.width / series.size.width, size.height / series.size.height)
                let drawn = CGSize(width: series.size.width * scale, height: series.size.height * scale)
                series.draw(in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                                       width: drawn.width, height: drawn.height))
            } else {
                UIColor.systemGray4.setFill()
                context.fill(bounds)
            }
            guard let numeral else { return }
            let band = CGRect(x: 0, y: size.height * 0.56, width: size.width, height: size.height * 0.26)
            HonbakoPaperSurface.backgroundColor.setFill()
            context.fill(band)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let font = UIFont.systemFont(ofSize: band.height * 0.62, weight: .heavy)
            let text = NSAttributedString(string: numeral, attributes: [
                .font: font, .foregroundColor: UIColor.black, .paragraphStyle: paragraph
            ])
            let height = text.boundingRect(with: band.size, options: .usesLineFragmentOrigin, context: nil).height
            text.draw(in: CGRect(x: band.minX, y: band.midY - height / 2, width: band.width, height: height))
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
