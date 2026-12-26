import UIKit

extension ReaderViewController {
    @MainActor
    func honbakoWaitForOpening(imageWarmup: Duration = .seconds(3)) async -> Bool {
        let time = HonbakoForegroundTime.shared
        let started = time.mark()
        var imagesAsked: HonbakoForegroundTime.Mark?
        func imagesOverdue(_ canPresentLoading: Bool) -> Bool {
            guard canPresentLoading else { return false }
            let asked = imagesAsked ?? time.mark()
            imagesAsked = asked
            return time.elapsed(since: asked) >= imageWarmup
        }
        var changed = false
        let settled = honbakoPageDidSettle
        honbakoPageDidSettle = {
            settled?()
            changed = true
        }
        defer { honbakoPageDidSettle = settled }
        while !Task.isCancelled, time.elapsed(since: started) < .seconds(30) {
            if honbakoOpeningFailureMessage != nil { return false }
            view.setNeedsLayout()
            view.layoutIfNeeded()
            switch reader?.openingStage {
            case nil:
                if currentPage > 0, pages.first?.chapterKey == chapter.key { return true }
            case .some:
                reader?.view.setNeedsLayout()
                reader?.view.layoutIfNeeded()
                let stage = reader?.openingStage
                if stage == .ready || imagesOverdue(stage == .laidOut) {
                    reader?.bookOpens()
                    return true
                }
            }
            changed = false
            do { for pause in 0..<5 where pause == 0 || !changed { try await Task.sleep(for: .milliseconds(8)) } }
            catch { return false }
        }
        return false
    }

    @MainActor
    func abandonOpening() {
        cancelChapterOpening()
        reader?.abandonOpening()
        let source = source
        let manga = manga
        let chapter = chapter
        if let source {
            Task { await HonbakoChapterPageListCache.shared.invalidate(.init(source: source, manga: manga, chapter: chapter), keepsList: true) }
        }
    }
}
