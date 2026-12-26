import SwiftUI
import UIKit

final class HonbakoReaderSettingsSheet<Content: View>: UIHostingController<Content> {
    private var bookContainer: UIView?
    private var library: UIView?

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard activePresentationController is UISheetPresentationController,
              let book = presentingViewController, let shelf = book.presentingViewController else { return }
        bookContainer = book.presentationController?.containerView
        library = shelf.view
        bookContainer?.accessibilityViewIsModal = false
        hideFromVoiceOver(true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        bookContainer?.accessibilityViewIsModal = true
        hideFromVoiceOver(false)
        bookContainer = nil
        library = nil
    }

    private func hideFromVoiceOver(_ hidden: Bool) {
        bookContainer?.accessibilityElementsHidden = hidden
        library?.accessibilityElementsHidden = hidden
    }
}
