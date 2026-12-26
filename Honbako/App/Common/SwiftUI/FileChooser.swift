import SwiftUI
import UniformTypeIdentifiers

struct FileChooser: UIViewControllerRepresentable {
    let kinds: [UTType]
    let onChoice: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let window = UIDocumentPickerViewController(forOpeningContentTypes: kinds, asCopy: true)
        window.delegate = context.coordinator
        return window
    }

    func updateUIViewController(_: UIDocumentPickerViewController, context: Context) { context.coordinator.onChoice = onChoice }
    func makeCoordinator() -> Listener { Listener(onChoice) }

    final class Listener: NSObject, UIDocumentPickerDelegate {
        var onChoice: (URL?) -> Void
        init(_ onChoice: @escaping (URL?) -> Void) { self.onChoice = onChoice }

        func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt files: [URL]) { onChoice(files.first) }
        func documentPickerWasCancelled(_: UIDocumentPickerViewController) { onChoice(nil) }
    }
}
