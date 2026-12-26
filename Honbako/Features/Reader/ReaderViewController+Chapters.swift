import HonbakoKit
import SafariServices
import SwiftUI
import UIKit

extension ReaderViewController {
    @objc func openWebView() {
        guard presentedViewController == nil, let url = chapter.url ?? manga.url,
              url.scheme == "https" || url.scheme == "http" else { return }
        present(SFSafariViewController(url: url), animated: true)
    }

    func loadNavbarTitle() {
        navigationItem.title = manga.title
        navigationItem.titleView = nil
        if #available(iOS 26.0, *) {
            var subtitle = chapterLabel
            #if HONBAKO_EXTERNAL_SOURCES
            if let language = honbakoAutomaticOpeningLanguage { subtitle += " · " + SourceLanguage.displayName(for: language) }
            #endif
            navigationItem.subtitle = subtitle
        } else {
            navigationItem.title = "\(chapterLabel) · \(manga.title)"
        }
    }

    var chapterLabel: String { name(of: chapter) }

    func name(of chapter: HonbakoKit.Chapter) -> String {
        if HonbakoSeriesVolumes.keepsVolumes(sourceKey: manga.sourceKey) { return HonbakoSeriesVolumes.title(for: chapter) }
        if let number = chapter.chapterNumber { return String(localized: "Chapter \(String(format: "%g", Double(number)))") }
        if let title = chapter.title, !title.isEmpty { return title }
        if let volume = chapter.volumeNumber { return String(localized: "Volume \(String(format: "%g", Double(volume)))") }
        return String(localized: "Chapter")
    }

    @objc func openChapterList() {
        guard presentedViewController == nil, !honbakoIsPreparingOpening, !honbakoIsClosing else { return }
        if let text = reader as? ReaderPagedTextViewController, text.contents.count >= 2 {
            openContents(of: text)
        } else {
            openChapterPicker()
        }
    }

    private func openContents(of text: ReaderPagedTextViewController) {
        cancelReaderNavigation(suspendImages: true)
        let list = HonbakoReaderContentsViewController(entries: text.contents, current: text.currentContentsIndex) { [weak self, weak text] index in
            self?.dismiss(animated: true) { text?.openContents(at: index) }
        }
        list.onDismiss = { [weak self] in self?.refreshReaderControls() }
        list.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        if session.run.all.count > 1 {
            let books = UIBarButtonItem(title: String(localized: "Chapters"), image: UIImage(systemName: "books.vertical"),
                                        primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true) { self?.openChapterPicker() }
            })
            list.navigationItem.leftBarButtonItem = books
        }
        let panel = UINavigationController(rootViewController: list)
        panel.preferredContentSize = CGSize(width: 340, height: 520)
        panel.modalPresentationStyle = .popover
        panel.popoverPresentationController?.sourceView = controls.toolbar.chaptersAnchorView
        panel.popoverPresentationController?.sourceRect = controls.toolbar.chaptersAnchorView.bounds
        present(panel, animated: true)
    }

    func openChapterPicker() {
        guard presentedViewController == nil else { return }
        cancelReaderNavigation(suspendImages: true)
        let picker = HonbakoReaderChaptersView(chapters: session.run.all, currentKey: chapter.key, currentPage: currentPage,
            currentTotalPages: totalPages, source: source, manga: manga,
            languageSelection: { [weak self] language, chapters in
                self?.session.choose(language, from: chapters)
            }, series: seriesSettingsContext(),
            canRead: { [weak self] in self?.session.canFetch($0) ?? false },
            downloaded: controls.downloadedChapterKeys,
            select: { [weak self] selected, resume in self?.selectChapter(selected, resume: resume) },
            close: { [weak self] in self?.dismiss(animated: true) })
        let panel = UIHostingController(rootView: picker.onDisappear { [weak self] in self?.refreshReaderControls() })
        let hasRoom = traitCollection.horizontalSizeClass == .regular && view.bounds.width >= HonbakoReaderChaptersView.twoColumnWidth + 100
        panel.preferredContentSize = CGSize(width: hasRoom ? min(760, view.bounds.width - 100) : 340, height: 520)
        panel.modalPresentationStyle = .popover
        panel.popoverPresentationController?.sourceView = controls.toolbar.chaptersAnchorView
        panel.popoverPresentationController?.sourceRect = controls.toolbar.chaptersAnchorView.bounds
        present(panel, animated: true)
        refreshDownloadedChapterKeys()
    }

    func refreshDownloadedChapterKeys() {
        let chapters = session.run.all.map(\.key), book = manga.identifier
        controls.downloadedChapterScan?.cancel()
        controls.downloadedChapterScan = Task { [weak self] in
            let kept = await OfflineShelf.device.names(of: book)
            guard let self, !Task.isCancelled else { return }
            controls.downloadedChapterKeys = Set(chapters.filter { kept.contains($0.asFileName) })
        }
    }

    func selectChapter(_ selected: HonbakoKit.Chapter, resume: Bool) {
        let page = currentPage
        dismiss(animated: true) { [weak self] in
            guard let self else { return }
            #if HONBAKO_EXTERNAL_SOURCES
            honbakoAutomaticOpeningLanguage = nil
            #endif
            let saved = resume ? LibraryDatabase.shared.onScreen.bookmark(of: session.identifier(of: selected)).map { Int($0.progress) } : nil
            go(to: selected, at: resume ? HonbakoChapterLanguage.resumePage(savedPage: saved, currentPage: page) : 1)
            revealControlsOnOpen()
        }
    }
}
