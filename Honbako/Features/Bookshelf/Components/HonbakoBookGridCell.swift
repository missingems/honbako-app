import SwiftUI

struct HonbakoBookGridCell: View {
    let book: HonbakoBook
    var body: some View {
        PhysicalBookView(book: book.presentation, style: .shelf)
            .frame(maxWidth: 250)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .contentShape(.rect)
            .accessibilityHidden(true)
    }
}
