import UIKit

enum ReadingPaper: String, CaseIterable {
    case `default`, sepia, paper, gray, eink

    static let setting = "Reader.textTheme"
    static let dayOrNight = "Reader.textAppearance"

    private struct Dye {
        let name: String
        let ground: UIColor
        var ink = UIColor(day: UIColor(white: 0, alpha: 0.9), night: UIColor(white: 1, alpha: 0.9))
    }

    private static let dyes: [Self: Dye] = [
        .default: Dye(name: "reader.text.color.plain", ground: .systemBackground, ink: .label),
        .sepia: Dye(name: "reader.text.color.sepia", ground: UIColor(day: .hex(0xFAF1E3), night: .hex(0x3B3226))),
        .paper: Dye(name: "reader.text.color.paper", ground: UIColor(day: .hex(0xF2F1EC), night: .hex(0x2E2E2B))),
        .gray: Dye(name: "reader.text.color.gray", ground: UIColor(day: .hex(0xD1D1D6), night: .hex(0x414141))),
        .eink: Dye(name: "reader.text.color.eInk", ground: UIColor(day: .hex(0xDEE2E6), night: .hex(0x1D2023)),
                   ink: UIColor(day: .hex(0x1E2124), night: .hex(0xD3D7DA)))
    ]

    private var dye: Dye { Self.dyes[self]! }
    var title: String { NSLocalizedString(dye.name) }
    var ground: UIColor { dye.ground }
    var ink: UIColor { dye.ink }

    var shadesEdges: Bool { self == .eink }

    static var chosen: Self { UserDefaults.standard.string(forKey: setting).flatMap(Self.init) ?? .default }

    private static var chosenStyle: UIUserInterfaceStyle? {
        let styles: [String: UIUserInterfaceStyle] = ["light": .light, "dark": .dark]
        return UserDefaults.standard.string(forKey: dayOrNight).flatMap { styles[$0] }
    }

    static var followsSystem: Bool { chosenStyle == nil }

    @MainActor static var systemStyle: UIUserInterfaceStyle = .unspecified

    @MainActor static var shownStyle: UIUserInterfaceStyle { chosenStyle ?? systemStyle }
    @MainActor static var shownGround: UIColor { shown(chosen.ground) }
    @MainActor static var shownInk: UIColor { shown(chosen.ink) }
    @MainActor static func paint(_ page: UIView) { page.backgroundColor = shownGround }

    @MainActor private static func shown(_ color: UIColor) -> UIColor {
        shownStyle == .unspecified ? color : color.resolvedColor(with: UITraitCollection(userInterfaceStyle: shownStyle))
    }
}

private extension UIColor {
    convenience init(day: UIColor, night: UIColor) {
        self.init { $0.userInterfaceStyle == .dark ? night : day }
    }

    static func hex(_ rgb: Int) -> UIColor {
        func channel(_ shift: Int) -> CGFloat { CGFloat(rgb >> shift & 0xFF) / 255 }
        return UIColor(red: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }
}
