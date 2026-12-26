import SwiftUI
import UIKit

enum HonbakoSystemLooks {
    static var hasGlass: Bool { if #available(iOS 26.0, *) { true } else { false } }

    static func glass(clear: Bool = false, tint: UIColor? = nil, isInteractive: Bool = false) -> UIVisualEffect {
        guard #available(iOS 26.0, *) else { return UIBlurEffect(style: clear ? .systemUltraThinMaterial : .systemThinMaterial) }
        let glass = UIGlassEffect(style: clear ? .clear : .regular)
        glass.tintColor = tint
        glass.isInteractive = isInteractive
        return glass
    }
}

extension UIVisualEffectView {
    func honbakoShowGlass(tint: UIColor? = nil, isInteractive: Bool = false) {
        effect = HonbakoSystemLooks.glass(tint: tint, isInteractive: isInteractive)
        if !HonbakoSystemLooks.hasGlass { contentView.backgroundColor = tint ?? .clear }
    }

    func honbakoRoundIntoCapsule() {
        if #available(iOS 26.0, *) {
            cornerConfiguration = .capsule()
        } else {
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
            layer.cornerCurve = .continuous
            clipsToBounds = true
        }
    }
}

extension Font {
    static var honbakoBigSymbol: Font {
        if #available(iOS 26.0, *) { .largeTitle.scaled(by: 1.5) } else { .system(size: 51) }
    }
}

extension View {
    @ViewBuilder func honbakoCapsuleGlass() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: .capsule)
        } else {
            background(.regularMaterial, in: .capsule)
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5).allowsHitTesting(false) }
        }
    }

    @ViewBuilder func honbakoPageButton() -> some View {
        let button = fontWeight(.medium).buttonBorderShape(.capsule).controlSize(.large)
        if #available(iOS 26.0, *) { button.buttonStyle(.glass) } else { button.buttonStyle(.bordered) }
    }

    @ViewBuilder func honbakoSafeAreaBar(edge: VerticalEdge, @ViewBuilder content: () -> some View) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: edge, spacing: 0, content: content)
        } else {
            safeAreaInset(edge: edge, spacing: 0, content: content)
        }
    }

    @ViewBuilder func honbakoSoftFooterEdge() -> some View {
        if #available(iOS 26.0, *) { self } else {
            mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    Color.black
                }
            }
            .padding(.top, -20)
        }
    }

    @ViewBuilder func honbakoSoftTopEdge(isHidden: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top).scrollEdgeEffectHidden(isHidden, for: .top)
        } else { self }
    }

    @ViewBuilder func honbakoHidesScrollEdges() -> some View {
        if #available(iOS 26.0, *) { scrollEdgeEffectHidden(true, for: .all) } else { self }
    }

    @ViewBuilder func honbakoSubtitle(_ subtitle: String?) -> some View {
        if #available(iOS 26.0, *), let subtitle { navigationSubtitle(Text(verbatim: subtitle)) } else { self }
    }
}

struct HonbakoGlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: 0) { content } } else { content }
    }
}

struct HonbakoToolbarGap: ToolbarContent {
    var placement = ToolbarItemPlacement.topBarTrailing

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: placement) }
    }
}

struct HonbakoHeaderBlur: View {
    let isShown: Bool

    var body: some View {
        Rectangle().fill(.ultraThinMaterial)
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.72), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .padding(.bottom, -14)
            .ignoresSafeArea(.container, edges: [.top, .horizontal])
            .opacity(isShown ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: isShown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
