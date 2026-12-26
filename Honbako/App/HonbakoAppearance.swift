import SwiftUI
import UIKit

enum HonbakoAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let storageKey = "Honbako.Appearance"
    var id: String { rawValue }

    static var chosen: Self { UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init) ?? .system }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    static func apply(to window: UIWindow) { window.overrideUserInterfaceStyle = chosen.style }

    @MainActor
    static func applyToAll() {
        for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows)
            where window.overrideUserInterfaceStyle != chosen.style {
            UIView.transition(with: window, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.35, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                apply(to: window)
            }
        }
    }
}
