import SwiftUI

struct HonbakoDuoSearchField: View {
    @Binding var query: String
    let wantsKeyboard: Bool
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Search", text: $query)
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { isFocused = false }
                .accessibilityIdentifier("Honbako.Search.Field")
            if !query.isEmpty {
                Button("Clear Text", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .frame(minWidth: 32, minHeight: 44)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, minHeight: 44)
        .honbakoCapsuleGlass()
        .contentShape(.capsule)
        .onTapGesture { isFocused = true }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .onAppear { isFocused = wantsKeyboard }
        .onChange(of: wantsKeyboard) { if !wantsKeyboard { isFocused = false } }
    }
}
