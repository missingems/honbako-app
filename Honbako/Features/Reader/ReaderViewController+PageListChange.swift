import HonbakoKit
import UIKit

extension ReaderViewController {
    func honbakoTakeUp(_ change: HonbakoPageListChange) {
        Task { [weak self] in
            while self?.honbakoTakesUp(change) == false {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }

    private func honbakoTakesUp(_ change: HonbakoPageListChange) -> Bool? {
        guard let source, change.key.sourceInstance == ObjectIdentifier(source), change.key.mangaKey == manga.key else { return nil }
        guard !honbakoIsPreparingOpening, !honbakoIsClosing else { return false }
        if let scroll = reader as? StripViewController { return scroll.honbakoTakeUp(change) }
        guard let pager = book, change.key == .init(source: source, manga: manga, chapter: chapter),
              change.isShown(by: pages) else { return nil }
        guard currentPage > 0, pager.isStill, honbakoShowsWholePages, !honbakoPanelsAreOn,
              !controls.scrubber.isInUse, controls.scrubberTurns == 0,
              presentedViewController == nil, honbakoJapanesePhraseController == nil else { return false }
        guard change.keepsPlace(currentPage) else { return nil }
        return pager.honbakoTakeUp(change)
    }
}
