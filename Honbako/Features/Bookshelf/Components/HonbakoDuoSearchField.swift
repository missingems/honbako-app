import SwiftUI
import UIKit

struct HonbakoDuoSearchField: View {
    @Binding var query: String
    let wantsKeyboard: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            HonbakoBarTextField(text: $query, wantsKeyboard: wantsKeyboard)
            if !query.isEmpty {
                Button("Clear Text", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .frame(minWidth: 32, minHeight: 44)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minWidth: 120, idealWidth: 2000, maxWidth: .infinity, minHeight: 44)
        .honbakoCapsuleGlass()
        .contentShape(.capsule)
    }
}

private struct HonbakoBarTextField: UIViewRepresentable {
    @Binding var text: String
    let wantsKeyboard: Bool

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.placeholder = String(localized: "Search")
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.returnKeyType = .search
        field.tintColor = .label
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.accessibilityIdentifier = "Honbako.Search.Field"
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.wantsKeyboard = wantsKeyboard
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.text = $text
        if field.text != text, field.markedTextRange == nil { field.text = text }
        if field.wantsKeyboard != wantsKeyboard {
            field.wantsKeyboard = wantsKeyboard
            if !wantsKeyboard { field.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Field, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? uiView.intrinsicContentSize.width, height: 44)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Field: UITextField {
        var wantsKeyboard = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, wantsKeyboard { becomeFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        @objc func changed(_ field: UITextField) { text.wrappedValue = field.text ?? "" }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return true
        }
    }
}
