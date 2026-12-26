import Combine
import HonbakoKit
import SwiftUI
import UIKit

final class ReaderNavigationController: UINavigationController {
    var reader: ReaderViewController {
        didSet { setViewControllers([reader], animated: false) }
    }
    private var orientationChanges: AnyCancellable?

    init(reader: ReaderViewController) {
        self.reader = reader
        super.init(rootViewController: reader)
        orientationChanges = NotificationCenter.default.publisher(for: .readerOrientation).sink { [weak self] _ in
            self?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Honbako builds its screens in code")
    }

    static var allowedOrientations: UIInterfaceOrientationMask {
        let choices: [String: UIInterfaceOrientationMask] = ["portrait": .portrait, "landscape": .landscape]
        return UserDefaults.standard.string(forKey: "Reader.orientation").flatMap { choices[$0] } ?? .all
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { Self.allowedOrientations }

    override var childForStatusBarStyle: UIViewController? { topViewController }
    override var childForStatusBarHidden: UIViewController? { topViewController }
}

private struct ReadingRequest {
    let source: HonbakoKit.Source?
    let manga: HonbakoKit.Manga
    let chapter: HonbakoKit.Chapter
    let startPage: Int?

    @MainActor func makeReader() -> ReaderViewController {
        ReaderViewController(source: source, manga: manga, chapter: chapter, startPage: startPage)
    }

    func isSameBook(as other: HonbakoKit.Manga) -> Bool {
        manga.sourceKey == other.sourceKey && manga.key == other.key
    }
}

struct HonbakoReaderScreen: View {
    private let request: ReadingRequest
    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter, startPage: Int? = nil) {
        request = ReadingRequest(source: source, manga: manga, chapter: chapter, startPage: startPage)
    }

    var body: some View {
        OpenReader(request: request)
            .onAppear { ReaderRotation.hold(to: ReaderNavigationController.allowedOrientations) }
            .onDisappear { ReaderRotation.hold(to: nil) }
            .onReceive(NotificationCenter.default.publisher(for: .readerOrientation)) { _ in
                ReaderRotation.hold(to: ReaderNavigationController.allowedOrientations)
            }
    }
}

private struct OpenReader: UIViewControllerRepresentable {
    let request: ReadingRequest

    final class Asked {
        var chapter: HonbakoKit.Chapter
        init(_ chapter: HonbakoKit.Chapter) { self.chapter = chapter }
    }

    func makeCoordinator() -> Asked { Asked(request.chapter) }

    func makeUIViewController(context _: Context) -> ReaderNavigationController {
        ReaderNavigationController(reader: request.makeReader())
    }

    func updateUIViewController(_ navigation: ReaderNavigationController, context: Context) {
        let asked = context.coordinator
        let asksForAnother = asked.chapter != request.chapter
        asked.chapter = request.chapter
        guard request.isSameBook(as: navigation.reader.manga) else {
            navigation.reader = request.makeReader()
            return
        }
        guard asksForAnother, navigation.reader.chapter != request.chapter else { return }
        navigation.reader.take(.entered(request.chapter))
        navigation.reader.loadCurrentChapter()
    }
}
