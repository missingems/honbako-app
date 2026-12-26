import HonbakoKit
import SwiftUI

struct HonbakoSourceBrowseView: View {
    @ObservedObject var model: HonbakoSourceBrowseModel
    @ObservedObject var opening: HonbakoGridOpeningState
    let insertion: HonbakoLibraryInsertionState
    @Binding var tint: HonbakoCoverTint?
    @Binding var showsOptions: Bool
    var isOnTop = true
    var savedIDs: Set<MangaIdentifier> = []
    var add: ((HonbakoBook) async -> Void)?
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    let importBooks: (HonbakoImportPlace) -> Void
    @State private var sheet: Recovery?
    @State private var isRecovering = false
    @State private var lookahead = HonbakoGridLookahead()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Recovery: Identifiable {
        case server(String)
        var id: String {
            switch self {
            case .server(let key): "server." + key
            }
        }
    }

    private var reportsNothingListed: Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        model.source.provider is JavaExtensionRunner
        #else
        false
        #endif
    }

    @ViewBuilder private var standIn: some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .accessibilityLabel("Loading")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("Honbako.Source.Loading")
        case .empty:
            if model.options.searches || model.options.listingID != nil {
                ContentUnavailableView {
                    Label("No Results", systemImage: "magnifyingglass")
                } description: {
                    if model.options.trimmedQuery.isEmpty {
                        Text("Nothing here matches these filters.")
                    } else {
                        Text("Nothing here matches “\(model.options.trimmedQuery)”.")
                    }
                } actions: {
                    Button("Show All Titles") { Task { await model.apply(.all) } }
                    if model.offersFilters { Button("Change Filters") { showsOptions = true } }
                }
                .accessibilityIdentifier("Honbako.Source.NoResults")
            } else {
                ContentUnavailableView {
                    Label("No Books Here", systemImage: "books.vertical")
                } description: {
                    Text("This source didn’t list any books.")
                } actions: {
                    Button("Try Again") { Task { await model.load() } }
                    if reportsNothingListed {
                        Button("Report a Problem") {
                            Task {
                                let family = await HonbakoOpenFailure.context(sourceKey: model.source.key).family
                                await HonbakoProblemReport.make(.nothingListed, sourceKey: model.source.key, family: family, error: nil).write()
                            }
                        }
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("Honbako.Source.Report")
                    }
                }
                .accessibilityIdentifier("Honbako.Source.Empty")
            }
        case .failed(let failure):
            ContentUnavailableView {
                Label(failure.title, systemImage: failure.failure.kind == .offline ? "wifi.slash" : "exclamationmark.triangle")
            } description: {
                Text(failure.message)
            } actions: {
                Button(failure.primaryTitle) { recover(from: failure) }
                    .disabled(isRecovering)
                if let report = failure.failure.report {
                    Button("Report a Problem") { report.write() }
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("Honbako.Source.Report")
                }
            }
            .accessibilityIdentifier("Honbako.Source.Failure")
        case .loaded:
            EmptyView()
        }
    }

    var body: some View {
        Group {
            if model.phase == .loaded { grid } else { HonbakoGridStandIn { standIn } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Int.self) { [isLarge = dynamicTypeSize.isAccessibilitySize] geometry in
            HonbakoVolumeGridLayout(width: geometry.size.width, accessibilitySize: isLarge).screenful(height: geometry.size.height)
        } action: { model.screenful = $0 }
        #if DEBUG
        .onAppear { HonbakoLoadProbe.mark("sourceShown") }
        .onChange(of: model.phase == .loaded) { HonbakoLoadProbe.mark("sourceListed") }
        .task(id: model.phase == .loaded) { await HonbakoDebugServer.drive(model, add: add, openBook: openBook) }
        #endif
        .task { await model.loadIfNeeded() }
        .honbakoCoverTint(of: model.leadingBooks, isActive: !model.isLoading, into: $tint)
        .sheet(isPresented: $showsOptions) { HonbakoSourceOptionsSheet(model: model) }
        .sheet(item: $sheet, onDismiss: { Task { await model.load() } }) { recovery in
            switch recovery {
            case .server(let key): HonbakoSourceReconnectView(sourceID: key)
            }
        }
    }

    private var grid: some View {
        GeometryReader { geometry in
            let layout = HonbakoVolumeGridLayout(geometry: geometry, accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let screenful = layout.screenful(height: geometry.size.height)
            let openingBookID = opening.bookID ?? opening.heldSeriesID
            let _ = lookahead.show(model.books, columns: layout.columns.count, screenful: screenful,
                                   isOnTop: isOnTop && opening.isAtRest)
            ScrollView {
                VStack(spacing: 0) {
                    HonbakoGridTitleRow()
                    LazyVStack(spacing: 0) {
                        LazyVGrid(columns: layout.gridItems, spacing: HonbakoVolumeGridLayout.rowSpacing) {
                            ForEach(model.books) { book in
                                HonbakoSourceBrowseTile(book: book, openingBookID: openingBookID, insertion: insertion,
                                                        isInLibrary: savedIDs.contains(book.id), source: model.source, add: add,
                                                        openBook: openBook, appeared: { book in
                                    guard let place = lookahead.appeared(book.id) else { return }
                                    model.reached(place, screenful: lookahead.screenful)
                                })
                                .equatable()
                            }
                        }
                        .padding(.horizontal, HonbakoVolumeGridLayout.margin)
                        footer.padding(.top, 16)
                    }
                    .padding(.top, HonbakoVolumeGridLayout.topMargin)
                }
            }
            .honbakoGoesUnderHeader()
            .contentMargins(.bottom, 32, for: .scrollContent)
            .refreshable {
                HonbakoCoverArtworkLoader.shared.lookAgain(at: Array(model.books.prefix(24)))
                await HonbakoSeriesUpdateCache.shared.forget(sourceKey: model.source.key)
                await model.load()
            }
        }
        .accessibilityIdentifier("Honbako.Source.Grid")
        .onDisappear { lookahead.leave() }
        #if DEBUG
        .onAppear { HonbakoScrollHitchProbe.startIfRequested() }
        #endif
    }

    @ViewBuilder private var footer: some View {
        if model.moreFailed {
            Button("Try Again") { Task { await model.loadMore() } }
                .frame(minHeight: 44)
        } else if model.nextPage != nil {
            ProgressView()
                .accessibilityLabel("Loading")
                .frame(maxWidth: .infinity, minHeight: 44)
                .task(id: [model.shownGeneration, model.books.count]) { await model.loadMore() }
        }
    }

    private func recover(from failure: HonbakoSourceBrowseFailure) {
        switch failure.failure.recovery {
        case nil:
            reload {}
        case .turnOnSource:
            guard let key = failure.failure.disabledKey else { return reload {} }
            reload { await SourceList.shared.turn(key, on: true) }
        case .signInToServer, .openServerSettings:
            if let key = failure.failure.serverKey { sheet = .server(key) } else { importBooks(.server) }
        case .addSource:
            importBooks(HonbakoImportPlace.offered.last ?? .server)
        case .addPersonalServer:
            importBooks(.server)
        }
    }

    private func reload(after fix: @escaping () async -> Void) {
        guard !isRecovering else { return }
        isRecovering = true
        Task {
            await fix()
            await model.load()
            isRecovering = false
        }
    }
}

struct HonbakoSourceSortMenu: View {
    @ObservedObject var model: HonbakoSourceBrowseModel

    var body: some View {
        Menu {
            if !model.listings.isEmpty {
                Picker(selection: Binding(get: { model.options.searches ? "" : model.options.listingID ?? "" },
                                          set: { id in Task { await model.chooseListing(id.isEmpty ? nil : id) } })) {
                    Text("All Titles").tag("")
                    ForEach(model.listings) { listing in Text(verbatim: listing.name).tag(listing.id) }
                } label: { Text("Show") }
                .pickerStyle(.inline)
            }
            ForEach(model.sortFilters) { filter in
                if case .sort(let orders, _) = filter.kind, let current = model.sortValue(filter) {
                    let showsListing = model.options.listingID != nil && !model.options.searches
                    Picker(selection: Binding(get: { showsListing ? -1 : current.index }, set: { index in
                        Task { await model.chooseSort(.init(id: filter.id, index: index, ascending: current.ascending)) }
                    })) {
                        ForEach(orders.indices, id: \.self) { index in Text(verbatim: orders[index]).tag(index) }
                    } label: {
                        Text(verbatim: filter.title)
                    }
                    .pickerStyle(.inline)
                    Picker(selection: Binding(get: { showsListing ? nil : current.ascending }, set: { ascending in
                        guard let ascending else { return }
                        Task { await model.chooseSort(.init(id: filter.id, index: current.index, ascending: ascending)) }
                    })) {
                        Label("Ascending", systemImage: "arrow.up").tag(Optional(true))
                        Label("Descending", systemImage: "arrow.down").tag(Optional(false))
                    } label: { Text("Order") }
                    .pickerStyle(.inline)
                }
            }
        } label: { HonbakoMenuTitle(title: HonbakoSourceSortName.short(model.sortTitle)) }
        .accessibilityLabel("Sort By")
        .accessibilityValue(Text(verbatim: model.sortTitle))
        .accessibilityIdentifier("Honbako.Source.Sort.Menu")
    }
}

enum HonbakoSourceSortName {
    static func short(_ name: String) -> String {
        let words = name.lowercased()
        if ["latest", "newest", "recent", "last update", "new chapter"].contains(where: words.contains) { return String(localized: "Latest") }
        if words.contains("popular") { return String(localized: "Popular") }
        return name
    }
}

struct HonbakoSourceFiltersButton: View {
    @ObservedObject var model: HonbakoSourceBrowseModel
    @Binding var isPresented: Bool

    var body: some View {
        Button { isPresented = true } label: { HonbakoFilterMark(isOn: model.isFiltered) }
            .honbakoTint(isOn: model.isFiltered)
            .disabled(!model.offersFilters)
            .accessibilityValue(model.isFiltered ? String(localized: "Filters: \(model.filterCount)") : "")
            .accessibilityIdentifier("Honbako.Source.Filters.Button")
    }
}

struct HonbakoSourceBrowseTile: View, Equatable {
    let book: HonbakoBook
    let openingBookID: String?
    let insertion: HonbakoLibraryInsertionState
    var isInLibrary = false
    var source: HonbakoKit.Source?
    var offersLanguages = false
    var add: ((HonbakoBook) async -> Void)?
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    var appeared: ((HonbakoBook) -> Void)?
    @State private var anchor = HonbakoBookSourceAnchor()
    @State private var isOrigin = false
    @State private var isAdding = false
    @State private var languages: HonbakoSearchLanguageInfo?
    @State private var publication: HonbakoPublication?
    @State private var readableIn: HonbakoSearchLanguageInfo?
    @State private var isAsked = false

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.openingBookID == other.openingBookID && one.isInLibrary == other.isInLibrary && one.source === other.source
            && one.offersLanguages == other.offersLanguages && (one.add == nil) == (other.add == nil) && one.book == other.book
    }

    private var asksSource: Bool { source != nil && book.volumeCount == 0 && book.manga.chapters == nil }
    private var knownPublication: HonbakoPublication? {
        asksSource ? publication ?? HonbakoPublicationLoader.shared.known(book) : nil
    }
    private var covered: HonbakoBook {
        guard book.manga.cover?.isEmpty != false, let cover = knownPublication?.cover else { return book }
        var manga = book.manga
        manga.cover = cover
        return book.updating(manga: manga)
    }
    private var offersAdd: Bool { add != nil && !isInLibrary }

    private func askSource() async {
        guard let source, asksSource, openingBookID == nil else { return }
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        let found = await HonbakoPublicationLoader.shared.publication(of: book, from: source)
        guard !Task.isCancelled else { return }
        if offersLanguages, let codes = found?.languages {
            readableIn = HonbakoSearchLanguageInfo(chapterLanguages: codes, sourceLanguages: source.languages)
        }
        withAnimation(.easeOut(duration: 0.2)) {
            if let found { publication = found }
            isAsked = true
        }
    }

    private func addToLibrary() {
        guard let add, !isAdding, !isInLibrary else { return }
        isAdding = true
        Task { await add(book); isAdding = false }
    }

    @ViewBuilder private var actions: some View {
        if offersAdd { Button("Add to Library", systemImage: "plus", action: addToLibrary) }
        if let readableIn {
            Button("Languages", systemImage: "character.bubble") { languages = readableIn }
        }
    }

    var body: some View {
        let id = book.presentationID
        let isLifted = isOrigin && openingBookID == id
        VStack(alignment: .leading, spacing: 8) {
            HonbakoGridCoverTile(book: covered, anchor: anchor, openBook: { book, source in
                insertion.registerBrowse(anchor, for: id)
                isOrigin = true
                openBook(book, source)
            }, hasActions: offersAdd || readableIn != nil) { actions }
            .onAppear {
                insertion.registerBrowse(anchor, for: id)
                appeared?(book)
            }
            .overlay(alignment: .bottomTrailing) {
                if add != nil, !(isInLibrary && book.unreadBadgeCount != nil) {
                    HonbakoAddToLibraryButton(book: book, isInLibrary: isInLibrary, isAdding: isAdding, add: addToLibrary)
                }
            }
            .opacity(isLifted ? 0 : 1)
            HonbakoShelfBookLabels(book: book, publication: knownPublication, awaitsDetails: asksSource && !isAsked)
        }
        .task(id: openingBookID == nil) { await askSource() }
        .popover(item: $languages) { HonbakoSearchLanguageDetailsView(info: $0) }
        .accessibilityHidden(isLifted)
        .onChange(of: openingBookID) { if openingBookID == nil { isOrigin = false } }
    }
}

private struct HonbakoCoverTintReader: ViewModifier {
    let books: [HonbakoBook]
    let isActive: Bool
    let asksForCovers: Bool
    @Binding var tint: HonbakoCoverTint?

    private struct Request: Equatable {
        let ids: [MangaIdentifier]
        let covers: [URL?]
        let isActive: Bool
    }

    func body(content: Content) -> some View {
        content.task(id: Request(ids: books.map(\.id), covers: books.map(\.coverURL), isActive: isActive)) {
            guard isActive else { return }
            guard !books.isEmpty else { tint = nil; return }
            if asksForCovers { await HonbakoCoverArtworkLoader.shared.prepare([books[0]], timeout: .seconds(1)) }
            for attempt in 0..<40 {
                var settled = true
                for (index, book) in books.enumerated() {
                    switch await HonbakoCoverTintCache.shared.tint(for: book) {
                    case .ready(let found?) where found.hasColor:
                        guard !Task.isCancelled else { return }
                        if tint != found { tint = found }
                        return
                    case .ready:
                        if asksForCovers, index + 1 < books.count {
                            await HonbakoCoverArtworkLoader.shared.prepare([books[index + 1]], timeout: .seconds(1))
                        }
                        continue
                    case .pending:
                        settled = false
                    }
                    if index == 0, attempt < 4 { break }
                }
                guard !Task.isCancelled else { return }
                if settled { break }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            tint = nil
        }
    }
}

extension View {
    func honbakoCoverTint(of books: [HonbakoBook], isActive: Bool = true, asksForCovers: Bool = false,
                          into tint: Binding<HonbakoCoverTint?>) -> some View {
        modifier(HonbakoCoverTintReader(books: books, isActive: isActive, asksForCovers: asksForCovers, tint: tint))
    }
}
