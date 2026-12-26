import HonbakoKit
import SwiftUI

struct HonbakoReaderSeriesContext {
    let manga: HonbakoKit.Manga
    let chapters: [HonbakoKit.Chapter]
    let currentKey: String
    let source: HonbakoKit.Source?
    let japaneseLearningEnabled: Bool?
    var setJapaneseLearning: (Bool) -> Void = { _ in }
    let canRead: (HonbakoKit.Chapter) -> Bool
    var downloaded: Set<String> = []
    let switchLanguage: (String?, [HonbakoKit.Chapter], HonbakoKit.Chapter) -> Void
    let showChapters: (String) -> Void
}

@MainActor
final class HonbakoReaderSeriesModel: ObservableObject {
    let context: HonbakoReaderSeriesContext
    let chapters: [HonbakoKit.Chapter]
    let chapterState = HonbakoReaderChapterState()
    @Published var selectedLanguage: String {
        didSet {
            guard selectedLanguage != oldValue else { return }
            languageTask?.cancel()
            languageTask = Task { await switchLanguage() }
        }
    }
    private var languageTask: Task<Void, Never>?
    @Published var japaneseLearningEnabled: Bool
    @Published private(set) var committing = false
    @Published private(set) var languageNotice: String?
    @Published private(set) var noticeLanguage: String?

    init(context: HonbakoReaderSeriesContext) {
        self.context = context
        var chapters = context.chapters
        if let source = context.source, source.languages.count == 1, let language = source.languages.first {
            chapters = chapters.map { chapter in
                var chapter = chapter
                chapter.language = chapter.language ?? language
                return chapter
            }
        }
        self.chapters = chapters
        let current = chapters.first { $0.key == context.currentKey }
        selectedLanguage = HonbakoChapterLanguage.normalized(current?.language) ?? ""
        japaneseLearningEnabled = context.japaneseLearningEnabled ?? false
    }

    var currentChapter: HonbakoKit.Chapter? { chapters.first { $0.key == context.currentKey } }
    var currentLanguage: String { HonbakoChapterLanguage.normalized(currentChapter?.language) ?? "" }
    var languages: [String] { HonbakoLanguageChapterLoader.offeredLanguages(chapters: chapters) }
    var currentEditionCount: Int { HonbakoChapterLanguage.filter(chapters, language: currentLanguage).count }

    func cancel() { languageTask?.cancel() }

    func configure() async {
        await chapterState.configure(manga: context.manga, chapters: chapters,
            currentKey: context.currentKey, currentPage: 0, currentTotal: 0)
    }

    private func isReadable(_ chapter: HonbakoKit.Chapter) -> Bool {
        let downloaded = chapterState.offline[chapter.key].map { $0 == .kept }
            ?? context.downloaded.contains(chapter.key)
        if downloaded { return true }
        if let source = context.source,
           HonbakoChapterAvailability.shared.isUnavailable(source: source, manga: context.manga, chapter: chapter) {
            return false
        }
        return !chapter.locked && context.canRead(chapter)
    }

    func switchLanguage() async {
        languageNotice = nil
        noticeLanguage = nil
        let language = selectedLanguage
        guard !language.isEmpty, language != currentLanguage, let currentChapter, !committing,
              !Task.isCancelled else { return }
        let readable = chapters.filter(isReadable)
        guard let translated = HonbakoChapterLanguage.equivalent(to: currentChapter, in: readable, language: language) else {
            languageNotice = String(localized: "Your current chapter isn’t available in \(SourceLanguage.displayName(for: language)). Choose a chapter in this language to continue.")
            noticeLanguage = language
            return
        }
        committing = true
        defer { committing = false }
        do {
            try await HonbakoChapterLanguage.persist(language: language, chapters: chapters, manga: context.manga)
            try Task.checkCancellation()
            context.switchLanguage(language, chapters, translated)
        } catch is CancellationError {
        } catch {
            languageNotice = String(localized: "Your language choice couldn’t be saved. Try again.")
        }
    }
}

struct HonbakoReaderSeriesSections: View {
    @ObservedObject var model: HonbakoReaderSeriesModel
    let readingMode: ReaderModeRow?
    let requestPro: (HonbakoProFeature) -> Void
    @ObservedObject private var pro = HonbakoProStore.shared

    init(model: HonbakoReaderSeriesModel, readingMode: ReaderModeRow?, requestPro: @escaping (HonbakoProFeature) -> Void) {
        self.model = model
        self.readingMode = readingMode
        self.requestPro = requestPro
    }

    private var context: HonbakoReaderSeriesContext { model.context }
    private var languages: [String] { model.languages }
    private var showsCoverMode: Bool { HonbakoDeviceModel.isPhoneDuo }

    private var hasChoices: Bool {
        readingMode != nil || !languages.isEmpty || showsCoverMode || context.japaneseLearningEnabled != nil
    }

    var body: some View {
        if hasChoices { choices }
    }

    private var choices: some View {
        Section {
            readingMode
            language
            if showsCoverMode {
                HonbakoMangaCoverModeControl(mangaID: context.manga.identifier, isListRow: true, requestPro: { requestPro(.coverDisplay) })
            }
            if context.japaneseLearningEnabled != nil { romaji }
        } header: {
            Text(model.currentEditionCount > 1 ? "This Series" : "This Book").honbakoPaperInk()
        } footer: {
            if showsCoverMode {
                Text("Cover Mode needs Pro and uses the camera. Nothing is recorded.").honbakoPaperInk()
            }
        }
        .disabled(model.committing)
    }

    private var romaji: some View {
        Toggle("Romaji on Page", isOn: Binding(
            get: { model.japaneseLearningEnabled && pro.hasPro && HonbakoProStore.cachedHasPro },
            set: { enabled in
                guard !enabled || (pro.hasPro && HonbakoProStore.cachedHasPro) else {
                    requestPro(.japaneseGuide); return
                }
                model.japaneseLearningEnabled = enabled
                context.setJapaneseLearning(enabled)
            }
        ))
        .tint(Color(uiColor: .systemGreen))
        .accessibilityIdentifier("Honbako.Reader.Japanese.ToggleInSettings")
        .onChange(of: pro.hasPro) { _, enabled in
            guard !enabled else { return }
            model.japaneseLearningEnabled = false
            context.setJapaneseLearning(false)
        }
    }

    @ViewBuilder private var language: some View {
        if languages.count > 1 || (languages.count == 1 && model.selectedLanguage.isEmpty) {
            Picker("Language", selection: $model.selectedLanguage) {
                if model.selectedLanguage.isEmpty { Text(NSLocalizedString("general.unknown")).tag("") }
                ForEach(languages, id: \.self) { code in
                    Text(SourceLanguage.displayName(for: code)).tag(code)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("Honbako.Reader.Language")
            .accessibilityHint("Continues the matching chapter in the selected language when available.")
        } else if let language = languages.first {
            LabeledContent("Language") {
                Text(SourceLanguage.displayName(for: language)).honbakoPaperInk()
            }
            .accessibilityIdentifier("Honbako.Reader.Language")
        }
        if let languageNotice = model.languageNotice {
            Text(languageNotice).honbakoPaperInk()
            if let noticeLanguage = model.noticeLanguage {
                Button("Show Chapters", systemImage: "list.bullet") { context.showChapters(noticeLanguage) }
                    .accessibilityIdentifier("Honbako.Reader.Language.ShowChapters")
            }
        }
    }
}

struct HonbakoReaderSeriesActions: View {
    @ObservedObject var model: HonbakoReaderSeriesModel
    let requestPro: (HonbakoProFeature) -> Void

    var body: some View {
        if let current = model.currentChapter {
            HonbakoReaderActionsView(manga: model.context.manga, chapter: current,
                chapters: HonbakoChapterLanguage.filter(model.chapters, language: model.currentLanguage),
                sourceAvailable: model.context.source != nil, chapterState: model.chapterState, requestPro: requestPro)
                .disabled(model.committing)
        }
    }
}
