import HonbakoKit
import UIKit

extension ReaderPagedTextViewController {
    final class ChapterTransitionViewController: UIViewController {
        let chapter: HonbakoKit.Chapter?
        let forward: Bool
        private let info: ReaderInfoPageView
        private var counted = false
        private var accessChange: NSObjectProtocol?
        private let transition: (ChapterTransitionViewController) -> Void

        init(current: HonbakoKit.Chapter?, chapter: HonbakoKit.Chapter?, forward: Bool,
             transition: @escaping (ChapterTransitionViewController) -> Void) {
            self.chapter = chapter
            self.forward = forward
            self.transition = transition
            info = ReaderInfoPageView(ReaderChapterCrossing(side: forward ? .next : .previous, from: current, to: chapter))
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

        override func loadView() {
            view = info
            info.applyTextTheme()
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            guard forward, chapter != nil, let number = info.crossing.from?.chapterNumber,
                  let page = HonbakoChapterAds.shared.page(ending: String(localized: "Chapter \(String(format: "%g", Double(number))) End"))
            else { return }
            info.show(page)
            accessChange = NotificationCenter.default.addObserver(forName: HonbakoProStore.entitlementChangedNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if !HonbakoChapterAds.shared.isOn { self?.info.removeAd() }
                }
            }
        }

        deinit {
            if let accessChange { NotificationCenter.default.removeObserver(accessChange) }
        }

        var showsAd: Bool { info.adPage != nil }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard forward, chapter != nil, !counted else { return }
            counted = true
            if let page = info.adPage, !page.isDescendant(of: info) { info.removeAd() }
            if let page = info.adPage { HonbakoChapterAds.shared.shown(page) } else { HonbakoChapterAds.shared.chapterEnded() }
        }

        func performTransition() {
            guard chapter != nil else { return }
            transition(self)
        }
    }

    final class ChapterGateViewController: UIViewController {
        let chapterEnd: ChapterTransitionViewController

        init(chapterEnd: ChapterTransitionViewController) {
            self.chapterEnd = chapterEnd
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

        override func viewDidLoad() {
            super.viewDidLoad()
            ReadingPaper.paint(view)
        }
    }
}
