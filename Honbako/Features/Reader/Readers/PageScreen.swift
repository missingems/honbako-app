import HonbakoKit
import UIKit

enum PageEvent {
    case entered(HonbakoKit.Chapter)
    case listed([ChapterPage])
    case showing(ClosedRange<Int>, height: Double?)
    case showingIndex
    case finished
    case looksDifferent
    case uncovered
    case touched
    case turning
    case dragged
}

@MainActor
protocol PageScreenHost: AnyObject {
    var barsHidden: Bool { get }
    var isOpeningBook: Bool { get }
    func neighbour(_ side: ChapterRun.Side, of chapter: HonbakoKit.Chapter) -> HonbakoKit.Chapter?
    func endsBook(after chapter: HonbakoKit.Chapter) -> Bool
    func name(of chapter: HonbakoKit.Chapter) -> String
    func take(_ event: PageEvent)
}

@MainActor
protocol PageScreen: UIViewController {
    var host: PageScreenHost? { get set }
    var readingMode: ReadingMode { get set }
    var pageList: ChapterPages { get }

    func open(_ chapter: HonbakoKit.Chapter, at page: Int)
    func turn(left: Bool)
    func go(toPage page: Int)
    func abandonOpening()

    var pageInFocus: Int { get }
    var showsChapterEnd: Bool { get }

    var openingStage: PageOpeningStage? { get }
    func bookOpens()
    func neighboursChanged()
    func shiftPairs()
    func stopMoving()

    var isStill: Bool { get }
    var pairsPages: Bool { get }
    var isBook: Bool { get }
    var showsAd: Bool { get }
    var isZoomedIn: Bool { get }
    var movesWithBars: Bool { get }
    var statusBarStyle: UIStatusBarStyle { get }
    var coachedPage: ChapterPage? { get }
    var strip: PageStrip { get }
    func pagesPassed(limit: Int) -> [UIImage]?
    var awaitsPassedPages: Bool { get }

    func configureJapaneseLearning(enabled: Bool, onSelect: HonbakoJapaneseSelectionHandler?)
    func setJapaneseLearningActive(_ active: Bool)
}

@MainActor
protocol PartedScreen: PageScreen {
    var contents: [ReaderTextLayout.ContentsEntry] { get }
    var currentContentsIndex: Int? { get }
    func openContents(at index: Int)
}

enum PageOpeningStage {
    case waiting
    case laidOut
    case ready
}

struct PageStrip {
    struct Order {
        let count: Int
        let current: Int
        let pairs: [[Int]]
    }

    var order: (() -> Order)?
    var page: ((_ place: Int) -> ChapterPage?)?
    var isInView: ((_ place: Int) -> Bool)?
    var prepares: ((_ place: Int) async -> Bool)?
    var glides: ((_ place: Int) async -> Bool)?
    var draws: ((_ place: Int, _ large: Bool) async -> UIImage?)?
    var drawn: ((_ place: Int, _ large: Bool) -> UIImage?)?
}

typealias HonbakoJapaneseSelectionHandler = @MainActor (HonbakoJapaneseRegion, Int?, CGRect) -> Void

extension PageScreen {
    var openingStage: PageOpeningStage? { nil }
    func bookOpens() {}
    func neighboursChanged() {}
    func shiftPairs() {}
    func stopMoving() {}

    var isStill: Bool { true }
    var pairsPages: Bool { false }
    var isBook: Bool { false }
    var showsAd: Bool { false }
    var isZoomedIn: Bool { false }
    var movesWithBars: Bool { false }
    var statusBarStyle: UIStatusBarStyle { .default }
    var coachedPage: ChapterPage? { nil }
    var strip: PageStrip { PageStrip() }
    func pagesPassed(limit _: Int) -> [UIImage]? { nil }
    var awaitsPassedPages: Bool { false }

    func configureJapaneseLearning(enabled _: Bool, onSelect _: HonbakoJapaneseSelectionHandler?) {}
    func setJapaneseLearningActive(_: Bool) {}
}
