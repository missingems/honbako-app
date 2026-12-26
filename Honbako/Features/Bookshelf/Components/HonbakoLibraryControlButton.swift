import SwiftUI

struct HonbakoLibraryControlButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .contentShape(.circle)
            .buttonStyle(.plain)
            .modifier(Glass(tint: reduceTransparency ? Color(uiColor: HonbakoPalette.scrubberUIColor) : HonbakoPalette.glassTint))
    }

    private struct Glass: ViewModifier {
        let tint: Color

        func body(content: Content) -> some View {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular.tint(tint).interactive(), in: .circle)
            } else {
                content.background(tint, in: .circle).background(.regularMaterial, in: .circle)
            }
        }
    }
}
