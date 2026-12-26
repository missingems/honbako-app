import SwiftUI
import UIKit

@MainActor
enum HonbakoBookPresentation {
    static func present(_ book: HonbakoBook, store: HonbakoLibraryStore, from presenter: UIViewController, visibility: HonbakoLibraryVisibility? = nil, source: HonbakoBookTransitionSource? = nil) {
        guard presenter.presentedViewController == nil else { source?.finish(); return }
        presenter.view.endEditing(true)
        let controller = UIHostingController(rootView: HonbakoBookDetailView(book: book, store: store))
        controller.view.accessibilityIdentifier = "Honbako.Book.Open.\(book.presentation.id)"
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        controller.navigationItem.largeTitleDisplayMode = .never
        let presentation = HonbakoBookNavigationController(rootViewController: controller)
        presentation.onBookDismissed = { [weak visibility] in
            source?.finish()
            visibility?.isObscured = false
        }
        presentation.modalPresentationStyle = .overFullScreen
        let options = UIViewController.Transition.ZoomOptions()
        options.dimmingColor = .clear
        options.alignmentRectProvider = { context in
            context.zoomedViewController.loadViewIfNeeded()
            guard let view = context.zoomedViewController.viewIfLoaded else { return nil }
            view.layoutIfNeeded()
            guard let target = zoomTarget(in: view), !target.bounds.isEmpty else { return nil }
            return target.convert(target.bounds, to: view)
        }
        presentation.preferredTransition = .zoom(options: options) { [weak source] _ in
            guard let view = source?.view, view.window != nil else { return nil }
            return view
        }
        presentation.view.backgroundColor = .clear
        presentation.view.isOpaque = false
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        presentation.navigationBar.standardAppearance = appearance
        presentation.navigationBar.scrollEdgeAppearance = appearance
        controller.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak presentation] _ in
            presentation?.dismiss(animated: true)
        })
        controller.navigationItem.leftBarButtonItem?.accessibilityIdentifier = "HonbakoCloseBook"
        controller.navigationItem.leftBarButtonItem?.accessibilityLabel = String(localized: "Close book")
        visibility?.isObscured = true
        presenter.present(presentation, animated: true)
    }
    private static func zoomTarget(in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == "Honbako.Book.ZoomTarget" { return view }
        for child in view.subviews {
            if let target = zoomTarget(in: child) { return target }
        }
        return nil
    }
}
