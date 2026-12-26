import SwiftUI
import UIKit

enum ReaderTextFont {
    static let userDefaultsKey = "Reader.textFontFamily"
    static let system = "System"
    static let serif = "System Serif"

    private static let families = [
        "Charter", "Georgia", "Iowan Old Style", "Palatino", "Baskerville", "Avenir Next",
        "Hiragino Mincho ProN", "Hiragino Sans"
    ]

    static func values(including current: String? = UserDefaults.standard.string(forKey: userDefaultsKey)) -> [String] {
        let installed = Set(UIFont.familyNames)
        var values = [system, serif] + families.filter(installed.contains)
        if let current, !values.contains(current), installed.contains(current) { values.append(current) }
        return values
    }

    static func title(for value: String) -> String {
        switch value {
        case system: NSLocalizedString("general.system", comment: "")
        case serif: "New York"
        case "Hiragino Mincho ProN": "Hiragino Mincho"
        default: value
        }
    }

    static func font(for value: String, size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size)
        switch value {
        case system:
            return base
        case serif:
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        default:
            guard !UIFont.fontNames(forFamilyName: value).isEmpty else { return UIFont(name: value, size: size) ?? base }
            let font = UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: value]), size: size)
            return font.familyName == value ? font : base
        }
    }

    static func swiftUIFont(for value: String, size: CGFloat) -> Font {
        switch value {
        case system: .system(size: size)
        case serif: .system(size: size, design: .serif)
        default: Font(font(for: value, size: size))
        }
    }
}
