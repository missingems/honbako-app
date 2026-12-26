import HonbakoKit
import SwiftUI
import UIKit

extension ReaderViewController {
    @objc func openReaderSettings() {
        guard presentedViewController == nil, !honbakoIsClosing else { return }
        cancelReaderNavigation(suspendImages: true)
        let panels: ReaderSettingsView.Panels? = !honbakoOffersPanels ? nil : .init(areOn: honbakoPanelsAreOn) { [weak self] in
            self?.dismiss(animated: true) {
                guard let self else { return }
                if self.honbakoPanelsAreOn { self.honbakoStopPanels() } else { self.honbakoStartPanels() }
            }
        }
        let settings = ReaderSettingsView(mangaId: manga.identifier, reader: kind,
            readerForMode: { [defaultReadingMode, sourceDecidesReader] mode in
                ReadingMode.resolve(series: mode, default: UserDefaults.standard.string(forKey: ReadingMode.preferenceKey),
                                    source: defaultReadingMode, sourceDecidesReader: sourceDecidesReader).scrolls ? .scroll : .paged
            }, series: seriesSettingsContext(), panels: panels,
            openPages: openPages)
        let sheet = HonbakoReaderSettingsSheet(rootView: settings.honbakoReaderTint().onDisappear { [weak self] in self?.refreshReaderControls() })
        sheet.overrideUserInterfaceStyle = kind == .text ? ReadingPaper.shownStyle : .unspecified
        let sheetController: UISheetPresentationController?
        if traitCollection.userInterfaceIdiom == .pad, let item = navigationItem.rightBarButtonItem {
            sheet.modalPresentationStyle = .popover
            sheet.preferredContentSize = CGSize(width: 380, height: min(640, view.bounds.height - 120))
            sheet.popoverPresentationController?.sourceItem = item
            sheetController = sheet.popoverPresentationController?.adaptiveSheetPresentationController
        } else {
            sheetController = sheet.sheetPresentationController
        }
        if let sheetController {
            sheetController.detents = [.medium(), .large()]
            sheetController.largestUndimmedDetentIdentifier = .medium
            sheetController.prefersGrabberVisible = true
            sheetController.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        present(sheet, animated: true)
    }

    func seriesSettingsContext() -> HonbakoReaderSeriesContext {
        HonbakoReaderSeriesContext(manga: manga, chapters: session.run.all, currentKey: chapter.key, source: source,
            japaneseLearningEnabled: honbakoJapaneseLearningAvailable ? honbakoJapaneseLearningEnabled : nil,
            setJapaneseLearning: { [weak self] in self?.honbakoSetJapaneseLearningEnabled($0) },
            canRead: { [weak self] in self?.session.canFetch($0) ?? false },
            downloaded: controls.downloadedChapterKeys,
            switchLanguage: { [weak self] language, chapters, translated in
                self?.session.choose(language, from: chapters)
                self?.selectChapter(translated, resume: true)
            },
            showChapters: { [weak self] language in
                self?.chapterListLanguage = language
                self?.dismiss(animated: true) { self?.openChapterPicker() }
            })
    }
}
