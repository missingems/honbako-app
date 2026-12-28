import SwiftUI

struct HonbakoMainView: View {
    let store: HonbakoLibraryStore
    @StateObject private var contents: HonbakoShelfContents
    @ObservedObject var opening: HonbakoGridOpeningState
    @ObservedObject var search: HonbakoSearchPresentation
    let insertion: HonbakoLibraryInsertionState
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    @StateObject private var tabs = HonbakoTabRouter()
    @ObservedObject private var inbox = HonbakoInbox.shared
    #if HONBAKO_JAVA_EXTENSIONS
    @ObservedObject private var extensionUpdates = JavaExtensionUpdates.shared
    #endif
    @State private var welcomePresented = false
    @AppStorage(HonbakoWelcomeGate.completionKey) private var welcomeCompletedVersion = 0
    @AppStorage(HonbakoLibraryFormatFilter.storageKey) private var formatChoice = ""
    @AppStorage(HonbakoLibraryTagFilter.storageKey) private var tagChoice = ""
    @AppStorage(HonbakoLibrarySort.storageKey) private var sortChoice = ""
    @State private var tagsSheet: TagsSheet?
    @State private var newTagBookID: MangaIdentifier?
    @State private var newTagRequest: HonbakoTagNameRequest?
    @ObservedObject private var automation = HonbakoAutomationService.shared
    @State private var approvalPrompt: ApprovalPrompt?
    @State private var whatsNew: HonbakoChangelog?
    @AppStorage(HonbakoWhatsNewGate.seenVersionKey) private var whatsNewSeenVersion = ""
    @State private var promptedApprovals: Set<String> = []
    @StateObject private var home = HonbakoHomeModel(keptIn: .standard)
    @State private var tint = HonbakoLiveAccent.shared.tint
    @State private var importPlace: HonbakoImportPlace?
    @State private var isPreparingImport = false
    @State private var isImportingFile = false
    @State private var filtersSource = false
    @State private var editing = HonbakoShelfEditing()
    @State private var header = HonbakoHomeHeader()
    @State private var screen = CGSize.zero
    @State private var windowControls: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var isRoomy = true
    @State private var hidesSidebar = UserDefaults.standard.bool(forKey: Self.hiddenSidebarKey)
    @State private var leavesRoom = !UserDefaults.standard.bool(forKey: Self.hiddenSidebarKey)
    @State private var isMakingRoom = false
    private static let hiddenSidebarKey = "Honbako.Sidebar.Hidden"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var resumesSearch = false

    private struct ApprovalPrompt: Identifiable { let id: String }

    private struct TagsSheet: Identifiable {
        let bookID: MangaIdentifier?
        var id: String { bookID?.description ?? "" }
    }

    init(store: HonbakoLibraryStore, opening: HonbakoGridOpeningState, search: HonbakoSearchPresentation,
         insertion: HonbakoLibraryInsertionState, openBook: @escaping (HonbakoBook, HonbakoBookTransitionSource?) -> Void) {
        self.store = store
        _contents = StateObject(wrappedValue: HonbakoShelfContents(store))
        self.opening = opening
        self.search = search
        self.insertion = insertion
        self.openBook = openBook
    }

    private var navigation: some View {
        NavigationStack {
            let browsed = home.selectedSourceKey.flatMap { home.browseModel(for: $0, store: store) }
            let showsShelf = browsed == nil && !showsResults
            let savedIDs = showsShelf ? [] : contents.ids
            let offers = browsed.map { home.offers(for: $0.source.key) } ?? .init(sort: offersShelfMenus, filters: offersShelfMenus)
            let shown: HonbakoHomeHeader.Grid = showsResults ? .results : browsed.map { .source($0.source.key) } ?? .shelf
            ZStack {
                HonbakoGridContentView(store: store, contents: contents, opening: opening, insertion: insertion, editing: editing,
                    revealSearch: { search.reveal() },
                    importBooks: importBooks, openBook: openBook, scrollToTop: tabs.libraryResets, isOnTop: showsShelf)
                    .equatable()
                    .environment(\.honbakoBookTagging, tagging)
                    .environment(\.honbakoGridPlace, .init(header: header, grid: .shelf, titleHeight: titleHeight))
                    .honbakoCoverTint(of: contents.tintBooks(tag: selectedTag), isActive: browsed == nil && contents.loadState == .loaded,
                                      asksForCovers: true, into: $tint)
                    .opacity(showsShelf ? 1 : 0)
                    .allowsHitTesting(showsShelf)
                    .accessibilityHidden(!showsShelf)
                if let browsed {
                    HonbakoSourceBrowseView(model: browsed, opening: opening, insertion: insertion, tint: $tint,
                        showsOptions: $filtersSource, isOnTop: !showsResults, savedIDs: savedIDs, add: { await store.add(book: $0) },
                        openBook: openBook, importBooks: { importPlace = $0 })
                        .environment(\.honbakoGridPlace, .init(header: header, grid: .source(browsed.source.key), titleHeight: titleHeight))
                        .id(browsed.source.key)
                        .opacity(showsResults ? 0 : 1)
                        .allowsHitTesting(!showsResults)
                        .accessibilityHidden(showsResults)
                        .transition(.opacity)
                }
                if showsResults {
                    HonbakoLibrarySearchView(store: store, opening: opening, insertion: insertion,
                        query: searchQuery, sourceKey: home.selectedSourceKey, savedIDs: savedIDs,
                        openBook: { book, source in
                            resumesSearch = store.isSearching
                            openBook(book, source)
                        }, importBooks: { importPlace = $0 })
                        .environment(\.honbakoGridPlace, .init(header: header, grid: .results, titleHeight: titleHeight))
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: browsed?.source.key)
            .animation(.easeInOut(duration: 0.2), value: showsResults)
            .opacity(isMakingRoom ? 0 : 1)
            .honbakoSafeAreaBar(edge: .top) {
                HonbakoHomeHeaderBar(header: header, grid: shown, title: titleHeight > 0 ? HonbakoHomeChip.library.title : nil) {
                    if searchesInRow, layout == .tabs { searchField.padding(.horizontal, HonbakoVolumeGridLayout.margin) }
                    if chips.count > 1, layout == .phone {
                        HonbakoHomeChipsBar(chips: chips, selectionID: highlightedChipID, select: select)
                            .equatable()
                    }
                }
            }
            .padding(.leading, isWidePad && isRoomy && leavesRoom ? HonbakoPadSidebarWidth : 0)
            .background {
                HonbakoTintedBackground(tint: tint)
                    .onGeometryChange(for: CGSize.self) { proxy in
                        CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                               height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
                    } action: { screen = $0 }
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        if #available(iOS 26.0, *) { proxy.containerCornerInsets.topLeading.width } else { 0 }
                    } action: { windowControls = $0 }
            }
            .navigationTitle(Text(verbatim: showsNoTitle ? "" : HonbakoHomeChip.library.title))
            .toolbarTitleDisplayMode(showsNoTitle ? .inline : .inlineLarge)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar {
                if let showSidebar {
                    ToolbarItem(placement: .topBarLeading) { HonbakoShowSidebarButton(show: showSidebar) }
                }
                if layout == .tabs, chips.count > 1 {
                    HonbakoToolbarGap(placement: .topBarLeading)
                    ToolbarItem(placement: .topBarLeading) {
                        HonbakoHomeMenu(chips: chips, chosen: highlightedChip, room: menuRoom, select: select).equatable()
                    }
                }
                if searchesInRow, layout != .tabs {
                    ToolbarItem(placement: .principal) {
                        searchField.padding(.leading, layout == .sidebar ? HonbakoPadSidebarWidth : 0)
                    }
                }
                if titleHeight > 0, HonbakoShelfRow.fits(title: HonbakoHomeChip.library.title, width: screen.width) {
                    ToolbarItem(placement: .principal) {
                        HonbakoHomeSmallTitle(header: header, grid: shown, title: HonbakoHomeChip.library.title)
                    }
                }
                if canEdit {
                    ToolbarItem(placement: layout == .phone && !HonbakoDeviceModel.isPhoneDuo ? .topBarLeading : .topBarTrailing) {
                        HonbakoShelfEditButton(editing: editing, isSymbol: HonbakoDeviceModel.isPhoneDuo)
                    }
                    if layout != .phone || HonbakoDeviceModel.isPhoneDuo { HonbakoToolbarGap() }
                }
                if !searchesInRow {
                    ToolbarItem(placement: .topBarTrailing) {
                        HonbakoImportMenu(isInBar: true, isBusy: isPreparingImport) { importPlace = $0 }.tint(Color.primary)
                    }
                }
                if offers.sort || offers.filters, !searchesInRow {
                    ToolbarItem(placement: .topBarTrailing) {
                        Group {
                            if let browsed { HonbakoSourceFiltersButton(model: browsed, isPresented: $filtersSource) } else { filterMenu }
                        }
                        .disabled(showsResults)
                    }
                }
                HonbakoToolbarGap()
                if Self.hasOwnSearchField {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(search.isPresented ? "Close Search" : "Search", systemImage: search.isPresented ? "xmark" : "magnifyingglass") {
                            if search.isPresented { closeSearch() } else { search.reveal() }
                        }
                        .tint(Color.primary)
                        .accessibilityIdentifier("Honbako.Library.Search")
                    }
                } else if #available(iOS 26.0, *) {
                    DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
                }
            }
            .modifier(HonbakoSystemSearch(isOn: !Self.hasOwnSearchField, search: search, close: closeSearch))
        }
    }

    private var searchField: some View {
        HonbakoDuoSearchField(query: $search.query, wantsKeyboard: search.requestsKeyboard)
    }

    private static let hasOwnSearchField = HonbakoDeviceModel.isPhoneDuo || !HonbakoSystemLooks.hasGlass
    private var isWidePad: Bool { UIDevice.current.userInterfaceIdiom == .pad && widthClass == .regular }
    private enum Layout {
        case phone
        case tabs
        case sidebar
    }

    private var layout: Layout { !isWidePad ? .phone : hidesSidebar || !isRoomy ? .tabs : .sidebar }
    private var showSidebar: (() -> Void)? { layout == .tabs && isRoomy ? { setSidebar(hidden: false) } : nil }
    private var menuRoom: CGFloat { ((screen.width - 340) / 2 - 125 - windowControls).rounded() }
    private var showsNoTitle: Bool { searchesInRow || layout != .phone || titleHeight > 0 }
    private var titleHeight: CGFloat { layout == .phone && !HonbakoDeviceModel.isPhoneDuo ? HonbakoHomeHeader.titleHeight : 0 }
    private var searchesInRow: Bool { Self.hasOwnSearchField && search.isPresented }
    private var canEdit: Bool {
        !showsResults && !searchesInRow && home.selectedSourceKey == nil && !contents.library.isEmpty
    }
    private var searchQuery: String { search.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var showsResults: Bool { search.isPresented && !searchQuery.isEmpty }

    private func runSearch() {
        store.searchSourceFilter = home.selectedSourceKey
        if showsResults { store.search(query: searchQuery) } else { store.cancelSearch(clearingResults: true) }
    }

    private func closeSearch() {
        search.query = ""
        search.dismiss()
    }

    private var importBooks: ((HonbakoImportPlace) -> Void)? {
        guard !home.chips.contains(where: { $0.sourceKey != nil }) else { return nil }
        return { importPlace = $0 }
    }

    private var places: some View {
        TabView(selection: Binding(get: { tabs.selection }, set: { tab in
            endEditing()
            tabs.choose(tab)
        })) {
            Tab(HonbakoAppTab.library.title, systemImage: HonbakoAppTab.library.systemImage, value: HonbakoAppTab.library) {
                navigation
                    .toolbarVisibility(layout == .sidebar ? .hidden : .automatic, for: .tabBar)
            }
            .accessibilityIdentifier(HonbakoAppTab.library.accessibilityIdentifier)
            Tab(HonbakoAppTab.notifications.title, systemImage: HonbakoAppTab.notifications.systemImage,
                value: HonbakoAppTab.notifications) {
                HonbakoInboxView(isShowing: tabs.selection == .notifications, showSidebar: showSidebar, openBook: { id in
                    guard let book = store.library.first(where: { $0.id == id }) else { return false }
                    open(book)
                    return true
                })
                .environment(\.honbakoPageTitlePlace, layout == .tabs ? .leading : .centred)
                .padding(.leading, layout == .sidebar ? HonbakoPadSidebarWidth : 0)
                .toolbarVisibility(layout == .sidebar ? .hidden : .automatic, for: .tabBar)
            }
            .badge(notificationCount)
            .accessibilityIdentifier(HonbakoAppTab.notifications.accessibilityIdentifier)
            Tab(HonbakoAppTab.settings.title, systemImage: HonbakoAppTab.settings.systemImage, value: HonbakoAppTab.settings) {
                HonbakoSourcesView(isUnderTabs: layout == .tabs, showSidebar: showSidebar)
                    .environment(\.honbakoShelfAccess, .init(store: store, browse: browse, open: { open($0) }))
                    .padding(.leading, layout == .sidebar ? HonbakoPadSidebarWidth : 0)
                    .toolbarVisibility(layout == .sidebar ? .hidden : .automatic, for: .tabBar)
            }
            .accessibilityIdentifier(HonbakoAppTab.settings.accessibilityIdentifier)
        }
        .modifier(HonbakoPadWindow(isRoomy: $isRoomy))
        .overlay(alignment: .leading) { sidebar }
    }

    private func go(to tab: HonbakoAppTab) {
        endEditing()
        tabs.show(tab)
    }

    @ViewBuilder private var sidebar: some View {
        if isWidePad, isRoomy {
            HonbakoHomeSidebar(chips: chips, selection: tabs.selection == .library ? .chip(highlightedChipID) : .tab(tabs.selection),
                               notifications: notificationCount) { place in
                switch place {
                case .tab(let tab): go(to: tab)
                case .chip(let id):
                    go(to: .library)
                    if let chip = chips.first(where: { $0.id == id }) { select(chip) }
                }
            } chooseLanguage: { chip in
                go(to: .library)
                select(chip)
            } hide: { setSidebar(hidden: true) }
            .equatable()
            .background {
                if tabs.selection == .library { HonbakoTintedBackground(tint: tint) } else { HonbakoPaperBackground().ignoresSafeArea() }
            }
            .offset(x: hidesSidebar ? -HonbakoPadSidebarWidth : 0)
            .allowsHitTesting(!hidesSidebar)
            .accessibilityHidden(hidesSidebar)
        }
    }

    private func setSidebar(hidden: Bool) {
        UserDefaults.standard.set(hidden, forKey: Self.hiddenSidebarKey)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { hidesSidebar = hidden }
        withAnimation(.easeOut(duration: 0.12)) { isMakingRoom = true } completion: {
            leavesRoom = !hidesSidebar
            withAnimation(.easeOut(duration: 0.22)) { isMakingRoom = false }
        }
    }

    private var searchedPlaces: some View {
        places
        .onChange(of: search.isPresented, initial: true) {
            guard search.isPresented else { return runSearch() }
            guard opening.bookID == nil, !welcomePresented else { return search.dismiss() }
            tabs.show(.library)
            runSearch()
        }
        .onChange(of: search.query) { if search.isPresented { runSearch() } }
        .onChange(of: home.selectedSourceKey) { if search.isPresented { runSearch() } }
    }

    var body: some View {
        searchedPlaces
        .honbakoTint()
        .onChange(of: tint) {
            HonbakoLiveAccent.shared.follow(tint)
            if home.selectedSourceKey == nil, !showsResults { HonbakoLiveAccent.shared.rememberShelf(tint) }
        }
        .honbakoTagNamePrompt($newTagRequest) { _, name in
            guard let id = newTagBookID else { return }
            newTagBookID = nil
            Task { await store.createTag(name, applyingTo: [id]) }
        }
        .sheet(item: $tagsSheet) { sheet in
            HonbakoTagsView(store: store, bookID: sheet.bookID)
        }
        .honbakoImporting(from: $importPlace, isPreparing: $isPreparingImport, isOpen: $isImportingFile,
                          didFinish: sourcesMayHaveChanged)
        .fullScreenCover(isPresented: $welcomePresented) {
            HonbakoWelcomeView(onFinish: finishWelcome)
                .interactiveDismissDisabled()
        }
        .sheet(item: $approvalPrompt, onDismiss: promptForApproval) { prompt in
            HonbakoAutomationApprovalSheet(jobID: prompt.id)
        }
        .sheet(item: $whatsNew, onDismiss: promptForApproval) { entry in
            HonbakoWhatsNewSheet(entry: entry)
        }
        .task {
            presentWelcomeIfNeeded()
            presentWhatsNewIfNeeded()
            await home.reload(from: store)
            await inbox.refreshSourceSetup()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in
            Task { await inbox.refreshSourceSetup() }
        }
        .onChange(of: tabs.selection != .library || home.selectedSourceKey != nil || search.isPresented || opening.bookID != nil) { _, isCovered in
            if isCovered { editing.end() }
        }
        .modifier(HonbakoHomeTracking(home: home, store: store, insertion: insertion, showsResults: showsResults))
        .onChange(of: automation.pendingApprovals.map(\.id), initial: true) { promptForApproval() }
        .onChange(of: tabs.selection) { old, new in
            promptForApproval()
            if old == .settings { sourcesMayHaveChanged() }
        }
        .onChange(of: tabs.libraryResets) {
            if opening.bookID == nil, search.isPresented { closeSearch() }
            guard opening.bookID == nil, highlightedChipID != HonbakoHomeChip.libraryID else { return }
            select(.library)
        }
        .onChange(of: opening.inboxRequested, initial: true) {
            guard opening.inboxRequested else { return }
            opening.inboxRequested = false
            guard !welcomePresented else { return }
            endEditing()
            tabs.show(.notifications)
        }
        .onChange(of: opening.bookID) {
            if opening.bookID != nil { tabs.bookWillOpen() } else { HonbakoLiveAccent.shared.leave() }
            if opening.bookID == nil, resumesSearch {
                resumesSearch = false
                if showsResults { runSearch() }
            }
            promptForApproval()
        }
        .onChange(of: opening.heldSeriesID) {
            if opening.heldSeriesID != nil { tabs.bookWillOpen() }
        }
        .onChange(of: isBusy) { promptForApproval() }
    }

    private var offersShelfMenus: Bool {
        contents.loadState != .loaded || contents.library.count > 1 || contents.formats.count > 1
            || !contents.userTags.isEmpty || !formatChoice.isEmpty || selectedTag != nil
    }

    private var filterMenu: some View {
        let formats = contents.formats
        let selectedFormat = HonbakoBookFormat(rawValue: formatChoice)
        let selectedTag = selectedTag
        return Menu {
            Section("Sort By") {
                Picker("Sort By", selection: Binding(get: { HonbakoLibrarySort(rawValue: sortChoice) ?? .newChapters },
                                                     set: { sortChoice = $0.rawValue })) {
                    ForEach(HonbakoLibrarySort.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if formats.count > 1 || selectedFormat != nil {
                Picker("Format", selection: $formatChoice) {
                    Label("All Books", systemImage: "books.vertical").tag("")
                    ForEach(formats + (selectedFormat.map { formats.contains($0) ? [] : [$0] } ?? [])) { format in
                        Label(format.title, systemImage: format.systemImage).tag(format.rawValue)
                    }
                }
                .pickerStyle(.inline)
            }
            if !tagChips.isEmpty {
                Section("Tags") {
                    ForEach(tagChips.compactMap(\.tagName), id: \.self) { tag in
                        Toggle(isOn: Binding(
                            get: { selectedTag.map { HonbakoTagName.matches($0, tag) } ?? false },
                            set: { $0 ? select(.tag(tag)) : select(.library) }
                        )) {
                            Label { Text(verbatim: tag) } icon: { Image(systemName: "tag") }
                        }
                    }
                }
            }
            Section {
                Button("Edit Tags…", systemImage: "tag") { showTags(for: nil) }
            }
        } label: { HonbakoFilterMark(isOn: selectedFormat != nil) }
        .honbakoTint(isOn: selectedFormat != nil)
        .accessibilityLabel("Filter")
        .accessibilityValue([selectedTag, selectedFormat?.title].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("Honbako.Library.Format")
    }

    private var tagChips: [HonbakoHomeChip] { contents.tagChips(remembering: tagChoice) }

    private var chips: [HonbakoHomeChip] { HonbakoHomeChip.inserting(tagChips, into: home.chips) }

    private var selectedTag: String? { contents.tag(for: tagChoice) }

    private var highlightedChipID: String {
        HonbakoHomeChip.highlighted(selectionID: home.selectionID, tag: selectedTag, among: chips)
    }

    private var highlightedChip: HonbakoHomeChip { chips.first { $0.id == highlightedChipID } ?? .library }

    private func select(_ chip: HonbakoHomeChip) {
        guard opening.bookID == nil else { return }
        guard chip.id != highlightedChipID || chip.sourceKey != highlightedChip.sourceKey else { return }
        let tag = chip.tagName ?? ""
        if tagChoice != tag { tagChoice = tag }
        #if DEBUG
        HonbakoLoadProbe.begin(chip.id)
        #endif
        home.select(chip)
    }

    private func browse(_ source: String) {
        guard let chip = chips.first(where: { $0.sourceKeys.contains(source) }) else { return }
        go(to: .library)
        select(chip)
    }

    private var tagging: HonbakoBookTagging {
        HonbakoBookTagging(tags: contents.userTags,
            setTag: { [store] tag, applied, book in
                Task { await store.setTag(tag, applied: applied, on: [book.id]) }
            },
            newTag: { book in
                newTagBookID = book.id
                newTagRequest = .new
            },
            editTags: { book in showTags(for: book.id) })
    }

    private func showTags(for bookID: MangaIdentifier?) {
        tagsSheet = TagsSheet(bookID: bookID)
    }

    private var isBusy: Bool {
        welcomePresented || tagsSheet != nil || newTagRequest != nil || importPlace != nil
            || isPreparingImport || isImportingFile || search.isPresented
    }

    private func promptForApproval() {
        guard approvalPrompt == nil, whatsNew == nil, tabs.allowsApprovalPrompt,
              !isBusy, opening.bookID == nil,
              let next = automation.pendingApprovals.first(where: { !promptedApprovals.contains($0.id) }) else { return }
        promptedApprovals.insert(next.id)
        approvalPrompt = .init(id: next.id)
    }

    private func presentWelcomeIfNeeded() {
        welcomePresented = HonbakoWelcomeGate.shouldPresent(completedVersion: welcomeCompletedVersion,
            environment: ProcessInfo.processInfo.environment)
    }

    private func presentWhatsNewIfNeeded() {
        let current = HonbakoChangelog.currentVersion
        if welcomeCompletedVersion == 0 {
            HonbakoWhatsNewGate.markSeen(current, in: .standard)
            return
        }
        guard HonbakoWhatsNewGate.entryToPresent(currentVersion: current,
                seenVersion: whatsNewSeenVersion.isEmpty ? nil : whatsNewSeenVersion,
                welcomeCompleted: welcomeCompletedVersion != 0,
                isTesting: HonbakoWhatsNewGate.isTesting(environment: ProcessInfo.processInfo.environment)) != nil else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !isBusy, opening.bookID == nil, approvalPrompt == nil, tabs.selection == .library,
                  let entry = HonbakoWhatsNewGate.entryToPresent(currentVersion: current,
                      seenVersion: whatsNewSeenVersion.isEmpty ? nil : whatsNewSeenVersion,
                      welcomeCompleted: welcomeCompletedVersion != 0, isTesting: false) else { return }
            HonbakoWhatsNewGate.markSeen(current, in: .standard)
            whatsNew = entry
        }
    }

    private func finishWelcome() {
        HonbakoWhatsNewGate.markSeen(HonbakoChangelog.currentVersion, in: .standard)
        let version = HonbakoWelcomeGate.completionVersion(from: welcomeCompletedVersion)
        if version != welcomeCompletedVersion { welcomeCompletedVersion = version }
        welcomePresented = false
    }

    private var notificationCount: Int {
        var count = inbox.badgeCount + automation.pendingApprovals.count
        #if HONBAKO_JAVA_EXTENSIONS
        if extensionUpdates.hasUnseen { count += 1 }
        #endif
        return count
    }

    private func sourcesMayHaveChanged() {
        Task {
            await home.reload(from: store)
            await home.retryFailedSelection()
            if search.isPresented { runSearch() }
        }
    }

    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func open(_ book: HonbakoBook) {
        guard opening.bookID == nil else { return }
        tabs.bookWillOpen()
        openBook(book, nil)
    }
}

private struct HonbakoSystemSearch: ViewModifier {
    let isOn: Bool
    @ObservedObject var search: HonbakoSearchPresentation
    let close: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), isOn {
            content
                .searchable(text: $search.query, isPresented: Binding(get: { search.isPresented },
                    set: { $0 ? search.reveal() : close() }), placement: .toolbar, prompt: Text("Search"))
                .searchToolbarBehavior(.minimize)
        } else { content }
    }
}

private struct HonbakoHomeTracking: ViewModifier {
    @ObservedObject var home: HonbakoHomeModel
    let store: HonbakoLibraryStore
    let insertion: HonbakoLibraryInsertionState
    let showsResults: Bool

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in reload() }
            .onReceive(NotificationCenter.default.publisher(for: .sourceArrived)) { _ in reload() }
            .onReceive(NotificationCenter.default.publisher(for: .sourceLeft)) { _ in reload() }
            .onChange(of: home.selectedSourceKey != nil || showsResults, initial: true) { _, covers in
                insertion.isBrowsingSource = covers
            }
    }

    private func reload() {
        Task { await home.reload(from: store) }
    }
}
