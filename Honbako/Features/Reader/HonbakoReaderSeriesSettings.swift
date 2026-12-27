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
    var discard: () -> Void = {}
    let switchLanguage: (String?, [HonbakoKit.Chapter], HonbakoKit.Chapter) -> Void
}

@MainActor
final class HonbakoReaderSeriesModel: ObservableObject {
    let context: HonbakoReaderSeriesContext
    let chapters: [HonbakoKit.Chapter]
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
    var choosesLanguage: Bool { languages.count > 1 || (languages.count == 1 && selectedLanguage.isEmpty) }
    var hasLanguage: Bool { !languages.isEmpty }
    var currentEditionCount: Int { HonbakoChapterLanguage.filter(chapters, language: currentLanguage).count }

    func cancel() { languageTask?.cancel() }

    private func isReadable(_ chapter: HonbakoKit.Chapter) -> Bool {
        if context.downloaded.contains(chapter.key) { return true }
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
    private var showsCoverMode: Bool { HonbakoDeviceModel.isPhoneDuo }

    private var hasChoices: Bool {
        readingMode != nil || showsCoverMode || context.japaneseLearningEnabled != nil
    }

    var body: some View {
        if hasChoices { choices }
    }

    private var choices: some View {
        Section {
            readingMode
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
}

struct HonbakoReaderSeriesPanel: View {
    @ObservedObject var model: HonbakoReaderSeriesModel
    let chapterState: HonbakoReaderChapterState
    let requestPro: (HonbakoProFeature) -> Void
    let showChapters: (String) -> Void
    @State private var about: String?
    @State private var showsAll = false
    private static let firstLines = 6

    private var manga: HonbakoKit.Manga { model.context.manga }
    private var description: String? {
        let text = (about ?? manga.description)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    var body: some View {
        List {
            Group {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: manga.title).font(.headline).accessibilityAddTraits(.isHeader)
                        if let authors = manga.authors, !authors.isEmpty {
                            Text(verbatim: authors.joined(separator: ", ")).font(.subheadline).honbakoPaperInk()
                        }
                    }
                    if let description {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: description).font(.subheadline).lineLimit(showsAll ? nil : Self.firstLines)
                                .accessibilityIdentifier("Honbako.Reader.Description")
                            if description.count > 240 {
                                Button(showsAll ? "Show Less" : "Show More") { showsAll.toggle() }
                                    .font(.subheadline.weight(.medium)).buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if model.hasLanguage { Section { language } }
                if let current = model.currentChapter {
                    HonbakoReaderActionsView(manga: manga, chapter: current,
                        chapters: HonbakoChapterLanguage.filter(model.chapters, language: model.currentLanguage),
                        sourceAvailable: model.context.source != nil, chapterState: chapterState, requestPro: requestPro,
                        discard: model.context.discard)
                }
            }
            .honbakoPaperRows()
        }
        .disabled(model.committing)
        .honbakoSoftTopEdge()
        .honbakoPaperListBackground()
        .accessibilityIdentifier("Honbako.Reader.Series")
        .task { await describe() }
    }

    private func describe() async {
        guard description == nil, let source = model.context.source else { return }
        about = try? await source.provider.refreshBook(manga: manga, needsDetails: true, needsChapters: false).description
    }

    @ViewBuilder private var language: some View {
        let languages = model.languages
        if model.choosesLanguage {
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
                Button("Show Chapters", systemImage: "list.bullet") { showChapters(noticeLanguage) }
                    .accessibilityIdentifier("Honbako.Reader.Language.ShowChapters")
            }
        }
    }
}
