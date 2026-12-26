@testable import Honbako
import Testing
import UIKit

@MainActor
@Suite("Live accent") struct HonbakoLiveAccentTests {
    private static let covers: [HonbakoCoverTint] = (0..<24).flatMap { hue in
        [0.2, 0.6, 1.0].flatMap { saturation in
            [0.3, 0.9].map { brightness in
                let c = HonbakoCoverTint.rgb(hue: Double(hue) / 24, saturation: saturation, brightness: brightness)
                return HonbakoCoverTint(red: c.0, green: c.1, blue: c.2)
            }
        }
    }

    private func channels(_ color: UIColor, dark: Bool, contrast: UIAccessibilityContrast = .normal) -> (rgb: (Double, Double, Double), alpha: Double) {
        let traits = UITraitCollection { $0.userInterfaceStyle = dark ? .dark : .light; $0.accessibilityContrast = contrast }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return ((r, g, b), a)
    }

    @Test("White reads on the fill, and the accent on the page, whatever cover it comes from", arguments: [false, true])
    func readable(dark: Bool) {
        let page = dark ? (0.0, 0.0, 0.0) : (1.0, 1.0, 1.0)
        for cover in Self.covers {
            let fill = channels(HonbakoLiveAccent.color(HonbakoPalette.actionUIColor, for: cover), dark: dark).rgb
            #expect(HonbakoCoverTint.contrast(fill, (1, 1, 1)) >= 4.5, "\(cover)")
            let accent = channels(HonbakoLiveAccent.color(HonbakoPalette.accentUIColor, for: cover), dark: dark).rgb
            #expect(HonbakoCoverTint.contrast(accent, page) >= 4.5, "\(cover)")
        }
    }

    @Test("The accent is as light as dune was, in the cover's own hue")
    func sameLightness() {
        for cover in Self.covers where cover.hasColor {
            let shade = cover.shade(luminance: 0.14)
            #expect(abs(HonbakoCoverTint.luminance(shade) - 0.14) < 0.004)
            let own = HonbakoCoverTint.hsb(red: cover.red, green: cover.green, blue: cover.blue).hue
            let hue = HonbakoCoverTint.hsb(red: shade.0, green: shade.1, blue: shade.2).hue
            let apart = abs(own - hue)
            #expect(min(apart, 1 - apart) < 0.01)
        }
    }

    @Test("A cover without colour, and Increase Contrast, keep dune")
    func fallsBack() {
        let grey = HonbakoCoverTint(red: 0.5, green: 0.5, blue: 0.5), red = HonbakoCoverTint(red: 0.9, green: 0.1, blue: 0.1)
        #expect(HonbakoLiveAccent.color(HonbakoPalette.accentUIColor, for: grey) == HonbakoPalette.accentUIColor)
        #expect(HonbakoLiveAccent.color(HonbakoPalette.accentUIColor, for: nil) == HonbakoPalette.accentUIColor)
        let high = channels(HonbakoLiveAccent.color(HonbakoPalette.accentUIColor, for: red), dark: false, contrast: .high)
        let dune = channels(HonbakoPalette.accentUIColor, dark: false, contrast: .high)
        #expect(high.rgb == dune.rgb)
    }

    @Test("Glass stays as see-through as it was")
    func keepsAlpha() {
        let red = HonbakoCoverTint(red: 0.9, green: 0.1, blue: 0.1)
        let glass = channels(HonbakoLiveAccent.color(HonbakoPalette.glassTintUIColor, for: red), dark: false)
        #expect(abs(glass.alpha - Double(HonbakoPalette.glassTintOpacity)) < 0.001)
    }

    @Test("The shelf's colour is there from the first frame of the next launch, and gone when the shelf has none") @MainActor
    func shelfColourIsRemembered() throws {
        let name = "honbako.accent.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(HonbakoLiveAccent(defaults: defaults).tint == nil)
        let orange = HonbakoCoverTint(red: 0.8, green: 0.4, blue: 0.2)
        HonbakoLiveAccent(defaults: defaults).rememberShelf(orange)
        #expect(HonbakoLiveAccent(defaults: defaults).tint == orange)
        HonbakoLiveAccent(defaults: defaults).rememberShelf(nil)
        #expect(HonbakoLiveAccent(defaults: defaults).tint == nil)
    }
}
