import UIKit

@MainActor
enum HonbakoReaderNavigationAppearance {
    static let surfaceColor = UIColor.white

    static func configure(_ appearance: UINavigationBarAppearance) {
        appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes.removeValue(forKey: .foregroundColor)
        appearance.largeTitleTextAttributes.removeValue(forKey: .foregroundColor)
        if #available(iOS 26.0, *) {
            appearance.subtitleTextAttributes[.foregroundColor] = UIColor(white: 0.30, alpha: 1)
        }
    }

    static func apply(to item: UINavigationItem) {
        let appearance = UINavigationBarAppearance()
        configure(appearance)
        item.standardAppearance = appearance
        item.compactAppearance = appearance
        item.scrollEdgeAppearance = appearance
        item.compactScrollEdgeAppearance = appearance
    }

    static func clear(from item: UINavigationItem) {
        item.standardAppearance = nil
        item.compactAppearance = nil
        item.scrollEdgeAppearance = nil
        item.compactScrollEdgeAppearance = nil
    }
}
