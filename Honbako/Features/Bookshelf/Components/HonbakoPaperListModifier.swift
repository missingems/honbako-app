import SwiftUI
import UIKit

struct HonbakoPaperListModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background { HonbakoPaperBackground().ignoresSafeArea() }
    }
}

struct HonbakoSheetPaperModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .modifier(HonbakoPaperListModifier())
            .presentationBackground { HonbakoPaperBackground() }
    }
}

enum HonbakoPaperInk {
    static let secondaryUIColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.710, green: 0.667, blue: 0.604, alpha: 1)
            : UIColor(red: 0.420, green: 0.369, blue: 0.306, alpha: 1)
    }

    static var secondary: Color { Color(uiColor: secondaryUIColor) }
}

extension View {
    func honbakoPaperListBackground() -> some View { modifier(HonbakoPaperListModifier()) }

    func honbakoSheetPaper() -> some View { modifier(HonbakoSheetPaperModifier()) }

    func honbakoPaperInk() -> some View { foregroundStyle(HonbakoPaperInk.secondary) }

    func honbakoPaperRows() -> some View {
        listRowBackground(HonbakoPaperBackground(surface: .card))
    }
}
