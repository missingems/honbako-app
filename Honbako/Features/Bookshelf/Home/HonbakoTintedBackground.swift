import SwiftUI

struct HonbakoTintedBackground: View {
    let tint: HonbakoCoverTint?

    var body: some View {
        HonbakoTintedWash(tint: tint)
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct HonbakoTintedWash: View {
    let tint: HonbakoCoverTint?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let wash = HonbakoCoverTint.shown(tint, increasedContrast: contrast == .increased,
                                          reduceTransparency: reduceTransparency)?.wash(dark: scheme == .dark)
        ZStack {
            Color(uiColor: .systemBackground)
            let color = wash.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) } ?? .clear
            let opacity = wash?.opacity ?? 0
            LinearGradient(stops: [.init(color: color.opacity(opacity), location: 0),
                                   .init(color: color.opacity(opacity * 0.45), location: 0.3),
                                   .init(color: color.opacity(0), location: 0.7)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(HonbakoCoverTint.fade(reduceMotion: reduceMotion).map { .easeInOut(duration: $0) }, value: wash)
    }
}
