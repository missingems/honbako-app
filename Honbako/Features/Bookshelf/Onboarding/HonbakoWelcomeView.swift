import SwiftUI
import UIKit

struct HonbakoWelcomeView: View {
    let onFinish: () -> Void
    @State private var appeared = false
    @State private var bottomInset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ViewThatFits(in: .vertical) {
            page(.regular)
            page(.compact)
            page(.essential)
            ScrollView { page(.regular) }
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(BottomBar { footer })
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .background { HonbakoPaperBackground().ignoresSafeArea() }
        .tint(HonbakoPalette.accent)
        .onAppear { appeared = true }
    }

    private func page(_ layout: Layout) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: layout.isCompact ? 24 : 48)
            content(layout)
            Spacer(minLength: layout.isCompact ? 4 : 10)
            Spacer(minLength: layout.isCompact ? 4 : 10)
        }
    }

    private func content(_ layout: Layout) -> some View {
        VStack(spacing: layout.isCompact ? 20 : 32) {
            VStack(spacing: layout.isCompact ? 12 : 20) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HonbakoWelcomeIcon(size: layout.isCompact ? 56 : 76)
                        .scaleEffect(appeared || reduceMotion ? 1 : 0.82)
                        .opacity(appeared || reduceMotion ? 1 : 0)
                        .animation(.spring(duration: 0.6, bounce: 0.3), value: appeared)
                }
                title
                    .modifier(Entrance(appeared: appeared, index: 0, reduceMotion: reduceMotion))
            }
            VStack(alignment: .leading, spacing: layout.isCompact ? 14 : 22) {
                ForEach(Array(layout.features.enumerated()), id: \.element.id) { index, feature in
                    HonbakoWelcomeFeatureRow(feature: feature)
                        .modifier(Entrance(appeared: appeared, index: index + 1, reduceMotion: reduceMotion))
                }
            }
        }
        .frame(maxWidth: 460)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
    }

    private enum Layout {
        case regular, compact, essential

        var isCompact: Bool { self != .regular }
        var features: [HonbakoWelcomeFeature] {
            self == .essential ? HonbakoWelcomeFeature.all.filter(\.isEssential) : HonbakoWelcomeFeature.all
        }
    }

    private var title: some View {
        Text("Welcome to \(Text(verbatim: "Honbako").foregroundStyle(HonbakoPalette.accent))")
        .font(.largeTitle.bold())
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("Honbako.Welcome.Title")
    }

    private var footer: some View {
        Button(action: onFinish) {
            Text("Continue")
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(HonbakoPalette.action)
        .foregroundStyle(HonbakoPalette.onAction)
        .controlSize(.large)
        .accessibilityIdentifier("Honbako.Welcome.Continue")
        .frame(maxWidth: 420)
        .padding(.horizontal, 32)
        .padding(.top, 12)
        .padding(.bottom, max(26 - bottomInset, -8))
        .frame(maxWidth: .infinity)
    }
}

private struct Entrance: ViewModifier {
    let appeared: Bool
    let index: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let shown = appeared || reduceMotion
        content
            .opacity(shown ? 1 : 0.25)
            .offset(y: shown ? 0 : 14)
            .animation(.easeOut(duration: 0.45).delay(0.05 * Double(index)), value: appeared)
    }
}

private struct HonbakoWelcomeIcon: View {
    let size: CGFloat
    private static let image = primaryAppIcon()

    var body: some View {
        Group {
            if let image = Self.image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            } else {
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: size * 0.74, weight: .regular))
                    .foregroundStyle(HonbakoPalette.accent)
                    .frame(height: size)
            }
        }
        .accessibilityHidden(true)
    }

    private static func primaryAppIcon() -> UIImage? {
        let info = Bundle.main.infoDictionary
        let icons = (info?["CFBundleIcons~ipad"] ?? info?["CFBundleIcons"]) as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        if let name = primary?["CFBundleIconName"] as? String, let image = UIImage(named: name) { return image }
        if let file = (primary?["CFBundleIconFiles"] as? [String])?.last { return UIImage(named: file) }
        return nil
    }
}

private struct BottomBar<Bar: View>: ViewModifier {
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.safeAreaBar(edge: .bottom, spacing: 0, content: bar)
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                bar().background { HonbakoPaperBackground().ignoresSafeArea(.container, edges: .bottom) }
            }
        }
    }
}

struct HonbakoWelcomeFeature: Identifiable {
    let id: String
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    var isEssential = true

    static var libraryDetail: LocalizedStringKey {
        #if HONBAKO_EXTERNAL_SOURCES
        "Import from Files, connect your own server, or add a source you own."
        #else
        "Import from Files, or connect your Komga, Kavita or Suwayomi server."
        #endif
    }

    static var all: [Self] {
        [
            .init(id: "library", symbol: "books.vertical", title: "Your Own Library", detail: libraryDetail),
            .init(id: "reading", symbol: "book.pages", title: "Made for Reading",
                  detail: "Swipe to turn pages, double-tap or spread two fingers to zoom, and pinch to close. Your place is always saved."),
            .init(id: "ai", symbol: "bubble.left.and.text.bubble.right", title: "Bring Your Own AI",
                  detail: "Connect your AI through MCP to explore your library and explain the page you’re on.",
                  isEssential: false),
            .init(id: "japanese", symbol: "character.book.closed.ja", title: "Read Japanese",
                  detail: "See readings over Japanese words, then tap one to hear or translate it.")
        ]
    }
}

private struct HonbakoWelcomeFeatureRow: View {
    let feature: HonbakoWelcomeFeature
    @ScaledMetric(relativeTo: .title) private var symbolWidth: CGFloat = 44

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: feature.symbol)
                .font(.title.weight(.regular))
                .foregroundStyle(HonbakoPalette.accent)
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title).font(.headline)
                Text(feature.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Honbako.Welcome.Feature.\(feature.id)")
    }
}
