import SwiftUI

struct SheetCloseButton: View {
    let action: () -> Void

    var body: some View {
        if #unavailable(iOS 26.0) {
            Button("Close", systemImage: "xmark", action: action)
        } else {
            Button(role: .close, action: action)
        }
    }
}
