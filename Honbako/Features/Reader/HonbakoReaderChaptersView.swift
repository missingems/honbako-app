import HonbakoKit
import SwiftUI

struct HonbakoReaderChaptersView: View {
    let currentKey: String
    let currentPage: Int
    let currentTotalPages: Int
    let source: HonbakoKit.Source?
    let manga: HonbakoKit.Manga?
    let languageSelection: ((String?, [HonbakoKit.Chapter]) -> Void)?
    let canRead: (HonbakoKit.Chapter) -> Bool
    private let downloadedAtOpen: Set<String>
    let select: (HonbakoKit.Chapter, Bool) -> Void
    let close: () -> Void

    @StateObject private var chapterState = HonbakoReaderChapterState()
    @ObservedObject private var availability = HonbakoChapterAvailability.shared
    @State private var requestedPro: HonbakoProFeature?
    @State private var chapters: [HonbakoKit.Chapter]
    @State private var selectedLanguage: String
    @State private var committing = false
    @State private var errorMessage: String?
    @State private var scrolledToCurrentChapter = false
    @State private var earlierPrompt: EarlierPrompt?
    @State private var series: HonbakoReaderSeriesModel?
    @State private var page = Page.chapters

    private enum Page: Hashable { case chapters, series }

    static let twoColumnWidth: CGFloat = 540
    private static let margin: CGFloat = 20
    private static let gutter: CGFloat = 16

    private struct EarlierPrompt: Identifiable {
        let chapter: HonbakoKit.Chapter
        let earlier: [HonbakoKit.Chapter]
        var id: String { chapter.key }
    }

    init(chapters: [HonbakoKit.Chapter], currentKey: String,
         currentPage: Int = 0, currentTotalPages: Int = 0,
         source: HonbakoKit.Source? = nil, manga: HonbakoKit.Manga? = nil,
         languageSelection: ((String?, [HonbakoKit.Chapter]) -> Void)? = nil,
         series: HonbakoReaderSeriesContext? = nil,
         canRead: @escaping (HonbakoKit.Chapter) -> Bool, downloaded: Set<String> = [],
         select: @escaping (HonbakoKit.Chapter, Bool) -> Void, close: @escaping () -> Void) {
        self.currentKey = currentKey
        self.currentPage = currentPage
        self.currentTotalPages = currentTotalPages
        self.source = source
        self.manga = manga
        self.languageSelection = languageSelection
        self.canRead = canRead
        downloadedAtOpen = downloaded
        self.select = select
        self.close = close
        _series = State(initialValue: series.map(HonbakoReaderSeriesModel.init(context:)))
        var chapters = chapters
        if let source, source.languages.count == 1, let language = source.languages.first {
            chapters = chapters.map { chapter in
                var chapter = chapter
                chapter.language = chapter.language ?? language
                return chapter
            }
        }
        _chapters = State(initialValue: chapters)
        let preferred = manga.flatMap { HonbakoChapterLanguage.persistedLanguage(mangaID: $0.identifier) }
        _selectedLanguage = State(initialValue: HonbakoChapterLanguage.activeLanguage(chapters: chapters,
            currentChapter: chapters.first(where: { $0.key == currentKey }), preferred: preferred) ?? "")
    }

    private var visibleChapters: [HonbakoKit.Chapter] {
        HonbakoChapterLanguage.filter(chapters, language: selectedLanguage)
    }

    private var currentChapter: HonbakoKit.Chapter? { chapters.first { $0.key == currentKey } }

    private var currentScrollTarget: String? {
        visibleChapters.contains(where: { $0.key == currentKey }) ? currentKey : nil
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let hasRoom = proxy.size.width >= Self.twoColumnWidth
                Group {
                    if let series, hasRoom {
                        HStack(spacing: 0) {
                            panel(series).contentMargins(.leading, Self.margin, for: .scrollContent)
                                .contentMargins(.trailing, Self.gutter / 2, for: .scrollContent)
                                .frame(width: min(340, proxy.size.width * 0.46))
                            chapterList.contentMargins(.leading, Self.gutter / 2, for: .scrollContent)
                                .contentMargins(.trailing, Self.margin, for: .scrollContent)
                        }
                    } else if let series {
                        ZStack {
                            chapterList.opacity(page == .chapters ? 1 : 0).allowsHitTesting(page == .chapters)
                                .accessibilityHidden(page != .chapters)
                            if page == .series { panel(series) }
                        }
                    } else {
                        chapterList
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(action: close).disabled(committing)
                    }
                    if series != nil, !hasRoom {
                        ToolbarItem(placement: .principal) {
                            Picker("Chapters", selection: $page) {
                                Text("Chapters").tag(Page.chapters)
                                Text("About").tag(Page.series)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            .accessibilityIdentifier("Honbako.Reader.ChaptersOrSeries")
                        }
                    }
                }
            }
            .honbakoSheetPaper()
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: chapters.map(\.key)) {
                await chapterState.configure(manga: manga, chapters: chapters, currentKey: currentKey,
                    currentPage: currentPage, currentTotal: currentTotalPages)
            }
        }
        .onDisappear { series?.cancel() }
        .sheet(item: $requestedPro) { feature in HonbakoProView(feature: feature) }
        .alert("Mark Earlier Chapters as Read?", isPresented: Binding(
            get: { earlierPrompt != nil }, set: { if !$0 { earlierPrompt = nil } }
        ), presenting: earlierPrompt) { prompt in
            Button("Keep Unread", role: .cancel) { finishEarlierPrompt(prompt, markRead: false) }
            Button("Mark as Read") { finishEarlierPrompt(prompt, markRead: true) }
        } message: { prompt in
            Text("There are \(prompt.earlier.count) earlier unread chapters in this language.")
        }
        .honbakoReaderTint()
        .interactiveDismissDisabled(committing)
    }

    private var chapterList: some View {
        ScrollViewReader { scroll in
            List { chapterSections }
                .honbakoSoftTopEdge()
                .honbakoPaperListBackground()
                .accessibilityIdentifier("Honbako.Reader.Chapters")
                .task(id: currentScrollTarget) {
                    guard let target = currentScrollTarget, !scrolledToCurrentChapter else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    scroll.scrollTo(target, anchor: .center)
                    scrolledToCurrentChapter = true
                }
        }
    }

    private func panel(_ series: HonbakoReaderSeriesModel) -> some View {
        HonbakoReaderSeriesPanel(model: series, chapterState: chapterState, requestPro: { requestedPro = $0 }) { language in
            selectedLanguage = language
            page = .chapters
        }
    }

    @ViewBuilder private var chapterSections: some View {
        if let message = errorMessage {
            Section {
                Text(message).honbakoPaperInk()
                Button("Try Again") { errorMessage = nil }
            }
        } else if visibleChapters.isEmpty {
            ContentUnavailableView("No Chapters", systemImage: "book.closed",
                description: Text("This source has no chapters in this language."))
        } else {
            let keepsVolumes = manga.map { HonbakoSeriesVolumes.keepsVolumes(sourceKey: $0.sourceKey) } == true
            Section {
                ForEach(visibleChapters, id: \.key) { chapter in
                    let unavailable = confirmedUnavailable(chapter)
                    let readable = isReadable(chapter)
                    let current = chapter.key == currentKey
                    HStack(spacing: 12) {
                        Button { Task { await choose(chapter, resumingTranslation: false) } } label: {
                            chapterLabel(chapter, keepsVolumes: keepsVolumes, readable: readable,
                                         unavailable: unavailable, current: current)
                        }
                        .buttonStyle(.plain)
                        .disabled(!readable || committing)
                        .accessibilityIdentifier("Honbako.Reader.Chapter.\(chapter.key)")
                        .accessibilityAddTraits(current ? .isSelected : [])
                        .accessibilityValue(unavailable ? String(localized: "Unavailable")
                            : current ? String(localized: "Currently reading") : "")
                        chapterDownloadMenu(chapter, unavailable: unavailable)
                    }
                    .id(chapter.key)
                    .listRowBackground(ZStack {
                        HonbakoPaperBackground(surface: .card)
                        if current { Rectangle().fill(.tint).opacity(0.16) }
                    })
                }
            }
        }
    }

    private func isDownloaded(_ chapter: HonbakoKit.Chapter) -> Bool {
        chapterState.offline[chapter.key].map { $0 == .kept } ?? downloadedAtOpen.contains(chapter.key)
    }

    private func confirmedUnavailable(_ chapter: HonbakoKit.Chapter) -> Bool {
        if isDownloaded(chapter) { return false }
        if let manga, let source, availability.isUnavailable(source: source, manga: manga, chapter: chapter) { return true }
        return chapter.locked
    }

    private func isReadable(_ chapter: HonbakoKit.Chapter) -> Bool {
        isDownloaded(chapter) || (canRead(chapter) && !confirmedUnavailable(chapter))
    }

    private func chapterLabel(_ chapter: HonbakoKit.Chapter, keepsVolumes: Bool, readable: Bool,
                              unavailable: Bool, current: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(keepsVolumes
                    ? HonbakoSeriesVolumes.title(for: chapter)
                    : chapter.chapterNumber.map { String(localized: "Chapter \(String(format: "%g", Double($0)))") }
                    ?? chapter.volumeNumber.map { String(localized: "Volume \(String(format: "%g", Double($0)))") }
                    ?? chapter.title ?? String(localized: "Chapter"))
                    .foregroundStyle(unavailable ? HonbakoPaperInk.secondary : Color.primary)
                if chapter.chapterNumber != nil || chapter.volumeNumber != nil, let title = chapter.title, !title.isEmpty {
                    Text(title).font(.subheadline).honbakoPaperInk()
                }
                HStack(spacing: 8) {
                    if let date = chapter.dateUploaded {
                        Text(date, format: .dateTime.year().month(.abbreviated).day())
                            .accessibilityIdentifier("Honbako.Reader.Chapter.ReleaseDate.\(chapter.key)")
                    } else {
                        Text("Date Unavailable")
                            .accessibilityIdentifier("Honbako.Reader.Chapter.ReleaseDate.\(chapter.key)")
                    }
                    Text("·").accessibilityHidden(true)
                    Text(chapterState.reading[chapter.key]?.label ?? String(localized: "Unread"))
                        .accessibilityIdentifier("Honbako.Reader.Chapter.Progress.\(chapter.key)")
                }
                .font(.caption)
                .honbakoPaperInk()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !readable { Image(systemName: "lock").honbakoPaperInk() }
            else if current { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
            else if chapterState.reading[chapter.key]?.completed == true {
                Image(systemName: "checkmark.circle").honbakoPaperInk()
            }
        }
        .contentShape(.rect)
    }

    private func chapterDownloadMenu(_ chapter: HonbakoKit.Chapter, unavailable: Bool) -> some View {
        let state = chapterState.offline[chapter.key] ?? .away
        return Menu {
            if state.isUnderway {
                Button("Cancel Download", systemImage: "xmark.circle") {
                    guard let manga else { return }
                    let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
                    Task { await OfflineKeeper.shared.stop([id]); await chapterState.refresh() }
                }
            } else if state == .kept {
                Button("Remove Download", systemImage: "trash", role: .destructive) {
                    guard let manga else { return }
                    let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
                    Task { await OfflineKeeper.shared.remove([id]); await chapterState.refresh() }
                }
            } else {
                Button(state == .failed ? String(localized: "Retry Download") : String(localized: "Download Chapter"),
                       systemImage: state == .failed ? "arrow.clockwise" : "arrow.down.circle") {
                    downloadChapter(chapter)
                }
                .disabled(source == nil || chapter.locked || unavailable)
            }
            #if HONBAKO_EXTERNAL_SOURCES
            Button("Copy Download Report", systemImage: "doc.on.clipboard") {
                guard let manga else { return }
                let source = source
                Task {
                    let report = await OfflineReport.make(manga: manga, chapter: chapter, readerSource: source)
                    UIPasteboard.general.string = report
                }
            }
            #endif
        } label: {
            VStack(spacing: 3) {
                if case let .saving(page, count) = state, count > 0 {
                    ProgressView(value: min(1, Double(page) / Double(count)))
                        .progressViewStyle(.circular)
                    Text("\(page)/\(count)").font(.caption)
                } else {
                    Image(systemName: state == .kept ? "checkmark.circle" : state == .failed ? "arrow.clockwise.circle"
                        : state.isUnderway ? "clock" : "arrow.down.circle")
                }
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Offline Options")
        .accessibilityIdentifier("Honbako.Reader.Chapter.Download.\(chapter.key)")
        .disabled(committing)
    }

    private func downloadChapter(_ chapter: HonbakoKit.Chapter) {
        guard HonbakoProStore.shared.hasPro else { requestedPro = .offline; return }
        guard let manga else { return }
        Task { await NewChapterDownloads.shared.keep([chapter], of: manga); await chapterState.refresh() }
    }

    private func choose(_ chapter: HonbakoKit.Chapter, resumingTranslation: Bool,
                        asksAboutEarlier: Bool = true) async {
        guard !committing, isReadable(chapter) else { return }
        committing = true
        defer { committing = false }
        do {
            if asksAboutEarlier, !resumingTranslation, chapter.key != currentKey, let manga,
               !Choices.readsInPrivate.value {
                let earlier = await HonbakoEarlierChapterMarking.unreadEarlier(than: chapter, in: chapters,
                                                                              mangaId: manga.identifier)
                try Task.checkCancellation()
                if !earlier.isEmpty {
                    earlierPrompt = EarlierPrompt(chapter: chapter, earlier: earlier)
                    return
                }
            }
            let language = HonbakoChapterLanguage.normalized(selectedLanguage) ?? HonbakoChapterLanguage.normalized(chapter.language)
            if let manga { try await HonbakoChapterLanguage.persist(language: language, chapters: chapters, manga: manga) }
            try Task.checkCancellation()
            languageSelection?(language, chapters)
            select(chapter, resumingTranslation)
        } catch is CancellationError { }
        catch {
            errorMessage = String(localized: "Your language choice couldn’t be saved. Try again.")
        }
    }

    private func finishEarlierPrompt(_ prompt: EarlierPrompt, markRead: Bool) {
        earlierPrompt = nil
        guard let manga else { return }
        HonbakoEarlierChapterMarking.setKeepsUnread(!markRead, manga: manga.identifier, language: prompt.chapter.language)
        Task {
            if markRead {
                await HonbakoEarlierChapterMarking.mark(prompt.earlier, mangaId: manga.identifier,
                                                        date: Date().addingTimeInterval(-1))
            }
            await choose(prompt.chapter, resumingTranslation: false, asksAboutEarlier: false)
        }
    }
}
