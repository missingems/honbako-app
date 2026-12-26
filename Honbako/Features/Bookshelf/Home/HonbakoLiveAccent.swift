import Combine
import SwiftUI
import UIKit

@MainActor
final class HonbakoLiveAccent: ObservableObject {
    static let shared = HonbakoLiveAccent()

    nonisolated private static var appDefaults: UserDefaults? {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? .standard : nil
    }

    @Published private(set) var tint: HonbakoCoverTint?
    private let defaults: UserDefaults?
    private static let shelfKey = "Honbako.Library.tint"

    init(defaults: UserDefaults? = HonbakoLiveAccent.appDefaults) {
        self.defaults = defaults
        tint = defaults?.data(forKey: Self.shelfKey).flatMap { try? JSONDecoder().decode(HonbakoCoverTint.self, from: $0) }
    }

    func rememberShelf(_ tint: HonbakoCoverTint?) {
        defaults?.set(tint.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.shelfKey)
    }
    private var book: HonbakoCoverTint??
    private var entering: Task<Void, Never>?

    var inReader: HonbakoCoverTint? { book ?? tint }

    func follow(_ tint: HonbakoCoverTint?) {
        if tint != self.tint { self.tint = tint }
    }

    func enter(_ opened: HonbakoBook, cache: HonbakoCoverTintCache = .shared) {
        entering?.cancel()
        book = nil
        entering = Task { [weak self] in
            for _ in 0..<20 {
                if case .ready(let found) = await cache.tint(for: opened) {
                    if !Task.isCancelled { self?.book = .some(found) }
                    return
                }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }

    func leave() {
        entering?.cancel()
        book = nil
    }

    static var accentUIColor: UIColor { color(HonbakoPalette.accentUIColor, for: shared.inReader) }
    static var scrubberUIColor: UIColor { color(HonbakoPalette.scrubberUIColor, for: shared.inReader) }
    static var glassTintUIColor: UIColor { color(HonbakoPalette.glassTintUIColor, for: shared.inReader) }

    static func resolved(_ palette: UIColor, for tint: HonbakoCoverTint?, dark: Bool, highContrast: Bool) -> Color {
        let shade = Shade(palette: palette, tint: tint, dark: dark, highContrast: highContrast,
                          reducesTransparency: UIAccessibility.isReduceTransparencyEnabled)
        if let known = shades[shade] { return known }
        let traits = UITraitCollection { $0.userInterfaceStyle = dark ? .dark : .light; $0.accessibilityContrast = highContrast ? .high : .normal }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color(palette, for: tint).resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let made = Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
        if shades.count >= 64 { shades.removeAll() }
        shades[shade] = made
        return made
    }

    private struct Shade: Hashable {
        let palette: UIColor, tint: HonbakoCoverTint?, dark: Bool, highContrast: Bool, reducesTransparency: Bool
    }
    private static var shades: [Shade: Color] = [:]

    nonisolated static func color(_ palette: UIColor, for tint: HonbakoCoverTint?) -> UIColor {
        guard let tint, tint.hasColor, !UIAccessibility.isReduceTransparencyEnabled else { return palette }
        return UIColor { traits in
            let base = palette.resolvedColor(with: traits)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard traits.accessibilityContrast != .high, base.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return base }
            let shade = tint.shade(luminance: HonbakoCoverTint.luminance((red, green, blue)))
            return UIColor(red: shade.0, green: shade.1, blue: shade.2, alpha: alpha)
        }
    }
}

extension HonbakoCoverTint {
    func shade(luminance target: Double) -> (Double, Double, Double) {
        let (hue, own, _) = Self.hsb(red: red, green: green, blue: blue)
        let saturation = min(0.78, max(0.38, own))
        func search(_ value: (Double) -> (Double, Double, Double), rising: Bool) -> (Double, Double, Double) {
            var low = 0.0, high = 1.0
            for _ in 0..<24 {
                let middle = (low + high) / 2
                if (Self.luminance(value(middle)) < target) == rising { low = middle } else { high = middle }
            }
            return value((low + high) / 2)
        }
        if Self.luminance(Self.rgb(hue: hue, saturation: saturation, brightness: 1)) >= target {
            return search({ Self.rgb(hue: hue, saturation: saturation, brightness: $0) }, rising: true)
        }
        return search({ Self.rgb(hue: hue, saturation: saturation * $0, brightness: 1) }, rising: false)
    }
}

private struct HonbakoLiveTint: ViewModifier {
    let palette: UIColor
    let inReader: Bool
    @ObservedObject private var live = HonbakoLiveAccent.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    init(palette: UIColor, inReader: Bool = false) {
        self.palette = palette
        self.inReader = inReader
    }

    func body(content: Content) -> some View {
        let color = HonbakoLiveAccent.resolved(palette, for: inReader ? live.inReader : live.tint, dark: scheme == .dark, highContrast: contrast == .increased)
        content.tint(color)
    }
}

struct HonbakoAccentFill<Outline: Shape>: View {
    let outline: Outline
    var palette = HonbakoPalette.accentUIColor
    @ObservedObject private var live = HonbakoLiveAccent.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ outline: Outline, palette: UIColor = HonbakoPalette.accentUIColor) {
        self.outline = outline
        self.palette = palette
    }

    var body: some View {
        let color = HonbakoLiveAccent.resolved(palette, for: live.tint, dark: scheme == .dark, highContrast: contrast == .increased)
        outline.fill(color)
            .animation(HonbakoCoverTint.fade(reduceMotion: reduceMotion).map { .easeInOut(duration: $0) }, value: color)
    }
}

extension View {
    func honbakoTint() -> some View { modifier(HonbakoLiveTint(palette: HonbakoPalette.accentUIColor)) }
    func honbakoReaderTint() -> some View { modifier(HonbakoLiveTint(palette: HonbakoPalette.accentUIColor, inReader: true)) }
    @ViewBuilder func honbakoTint(isOn: Bool) -> some View {
        if isOn { honbakoTint() } else { tint(Color.primary) }
    }
    func honbakoActionTint() -> some View { modifier(HonbakoLiveTint(palette: HonbakoPalette.actionUIColor)) }
}
