import UIKit

final class HonbakoDirectReaderController: UINavigationController {
    private(set) var content: UIViewController
    var onBookDismissed: (() -> Void)?
    var readerViewController: ReaderViewController? { content as? ReaderViewController }
    var bookTransition: HonbakoBookTransition?
    private var coverDisplaySession: HonbakoCoverDisplaySession?
    var offeringBackSwipes: Task<Void, Never>?

    init(content: UIViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
        modalPresentationCapturesStatusBarAppearance = true
        setViewControllers([content], animated: false)
        setNavigationBarHidden(true, animated: false)
        setToolbarHidden(true, animated: false)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }
    override var childForStatusBarHidden: UIViewController? { topViewController }
    override var childForStatusBarStyle: UIViewController? { topViewController }
    override var prefersStatusBarHidden: Bool { content.prefersStatusBarHidden }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        navigationBar.prefersLargeTitles = false
        navigationBar.isTranslucent = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bookTransition?.prioritizeBackSwipe()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        bookTransition?.prioritizeBackSwipe()
        bookInHandChanged()
    }

    @available(iOS 26.0, *)
    override func updateProperties() {
        super.updateProperties()
        coverDisplaySession?.updateAvailability()
    }

    func show(_ controller: UIViewController) {
        loadViewIfNeeded()
        content = controller
        setViewControllers([controller], animated: false)
        view.layoutIfNeeded()
        bookInHandChanged()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentingViewController == nil { finishDismissal() }
    }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        super.dismiss(animated: flag) { [weak self] in
            if self?.presentingViewController == nil { self?.finishDismissal() }
            completion?()
        }
    }

    private func finishDismissal() {
        offeringBackSwipes?.cancel()
        coverDisplaySession?.stop()
        coverDisplaySession = nil
        bookTransition?.uninstall()
        bookTransition = nil
        guard let action = onBookDismissed else { return }
        onBookDismissed = nil
        readerViewController?.honbakoBookDidClose()
        action()
    }

    func bookInHandChanged() {
        guard presentingViewController != nil, let reader = readerViewController else { return }
        let session = coverDisplaySession ?? HonbakoCoverDisplaySession { [weak self] in
            self?.offerBackSwipes { [weak self] in self?.coverDisplaySession?.showsCover ?? false }
        }
        coverDisplaySession = session
        let book = reader.bookInHand
        session.start(on: self, book: book, source: reader.source)
        HonbakoWidgetPublisher.shared.opened(book)
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "HonbakoDebugOffersBackSwipes") { offerBackSwipes { true } }
        #endif
    }
}
