import SwiftUI
import UIKit

enum HonbakoShowcaseTint {
    static func tile(hue: Double, dark: Bool) -> Color {
        Color(hue: hue, saturation: dark ? 0.42 : 0.5, brightness: dark ? 0.5 : 0.58)
    }

    static func symbol(hue: Double, dark: Bool) -> Color {
        Color(hue: hue, saturation: dark ? 0.3 : 0.55, brightness: dark ? 0.86 : 0.5)
    }

    static func wash(hue: Double, dark: Bool) -> LinearGradient {
        LinearGradient(colors: [
            Color(hue: hue, saturation: dark ? 0.45 : 0.3, brightness: dark ? 0.34 : 0.9).opacity(dark ? 0.7 : 0.45),
            Color(hue: hue, saturation: dark ? 0.5 : 0.4, brightness: dark ? 0.22 : 0.8).opacity(dark ? 0.8 : 0.6)
        ], startPoint: .top, endPoint: .bottom)
    }
}

struct HonbakoShowcaseIcon: View {
    let symbol: String
    let hue: Double
    @ScaledMetric(relativeTo: .headline) private var side: CGFloat = 40
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: side * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(HonbakoShowcaseTint.tile(hue: hue, dark: scheme == .dark),
                        in: RoundedRectangle(cornerRadius: side * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct HonbakoDeviceFrame: View {
    let image: UIImage
    private static let bezel: CGFloat = 0.032

    static func aspect(screen: CGSize) -> CGFloat {
        guard screen.width > 0, screen.height > 0 else { return 0.5 }
        let screenWidth = 1 - 2 * bezel
        return 1 / (screenWidth * screen.height / screen.width + 2 * bezel)
    }

    var body: some View {
        Color.clear
            .aspectRatio(Self.aspect(screen: image.size), contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    let edge = size.width * Self.bezel
                    let radius = min(size.width, size.height) * 0.15
                    ZStack {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Color(white: 0.09))
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color(white: 0.42), lineWidth: max(1, edge * 0.18))
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: size.width - edge * 2, height: size.height - edge * 2)
                            .clipShape(RoundedRectangle(cornerRadius: max(radius - edge, 0), style: .continuous))
                    }
                }
            }
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
            .accessibilityHidden(true)
    }
}

struct HonbakoShowcaseStage: View {
    let item: HonbakoShowcaseItem
    @Environment(\.colorScheme) private var scheme

    static func image(for item: HonbakoShowcaseItem, duo: Bool = HonbakoDeviceModel.isPhoneDuo) -> UIImage? {
        guard case .screenshot(let name) = item.media else { return nil }
        if duo, let image = UIImage(named: name + "Duo") { return image }
        return UIImage(named: name)
    }

    var body: some View {
        ZStack {
            HonbakoPaperBackground(surface: .card)
            HonbakoShowcaseTint.wash(hue: item.hue, dark: scheme == .dark)
            if let image = Self.image(for: item) {
                HonbakoDeviceFrame(image: image)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
            } else {
                Image(systemName: item.symbol)
                    .font(.system(size: 88, weight: .semibold))
                    .foregroundStyle(HonbakoShowcaseTint.symbol(hue: item.hue, dark: scheme == .dark))
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}
