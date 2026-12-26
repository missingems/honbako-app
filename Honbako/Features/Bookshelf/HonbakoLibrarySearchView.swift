import SwiftUI

struct HonbakoLibrarySearchView: View {
    @ObservedObject var store: HonbakoLibraryStore
    @ObservedObject var opening: HonbakoGridOpeningState
    let insertion: HonbakoLibraryInsertionState
    let query: String
    let sourceKey: String?
    let savedIDs: Set<MangaIdentifier>
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    let importBooks: (HonbakoImportPlace) -> Void
    @State private var matches = HonbakoLibraryMatches()
    @State private var touched: Set<MangaIdentifier> = []
    @State private var lookahead = HonbakoGridLookahead()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let own = sourceKey == nil
            ? Self.own(matches.books(matching: query, in: store.library), without: touched, in: store.searchSections) : []
        let sections = Self.sections(store.searchSections, without: own)
        let isHeld = store.isSearching && store.searchResultsAreStale
        Group {
            if own.isEmpty, sections.isEmpty {
                HonbakoGridStandIn {
                    if store.isSearching {
                        ProgressView().accessibilityLabel("Searching")
                            .accessibilityIdentifier("Honbako.Search.Loading")
                    } else { unavailable }
                }
            } else {
                grid(own: own, sections: sections, isHeld: isHeld)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: query) { touched = [] }
    }

    private func grid(own: [HonbakoBook], sections: [HonbakoSearchSourceSection], isHeld: Bool) -> some View {
        GeometryReader { geometry in
            let layout = HonbakoVolumeGridLayout(geometry: geometry, accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let _ = lookahead.show(own + sections.flatMap(\.books), columns: layout.columns.count,
                                   screenful: layout.screenful(height: geometry.size.height), isOnTop: opening.isAtRest)
            ScrollView {
                VStack(spacing: 0) {
                    HonbakoGridTitleRow()
                    LazyVStack(spacing: 16) {
                        LazyVGrid(columns: layout.gridItems, alignment: .leading, spacing: HonbakoVolumeGridLayout.rowSpacing) {
                            if !own.isEmpty {
                                Section { tiles(own, offersAdd: false) } header: { header(String(localized: "Library"), id: "library") }
                            }
                            ForEach(sections) { section in
                                Section { tiles(section.books) } header: {
                                    if sourceKey == nil { header(section.name, id: section.sourceKey) }
                                }
                                .opacity(isHeld ? 0.45 : 1)
                            }
                        }
                        .padding(.horizontal, HonbakoVolumeGridLayout.margin)
                        footer(hasSources: !sections.isEmpty)
                    }
                    .padding(.top, HonbakoVolumeGridLayout.topMargin)
                }
            }
            .honbakoGoesUnderHeader()
            .contentMargins(.bottom, 32, for: .scrollContent)
            .scrollDismissesKeyboard(.immediately)
        }
        .accessibilityIdentifier("Honbako.Search.Results")
        .onDisappear { lookahead.leave() }
    }

    @ViewBuilder private func tiles(_ books: [HonbakoBook], offersAdd: Bool = true) -> some View {
        if offersAdd { ForEach(books) { tile($0, offersAdd: true) } }
        else { ForEach(books, id: \.presentationID) { tile($0, offersAdd: false) } }
    }

    private func tile(_ book: HonbakoBook, offersAdd: Bool) -> some View {
        HonbakoSourceBrowseTile(book: book, openingBookID: opening.bookID ?? opening.heldSeriesID, insertion: insertion,
            isInLibrary: savedIDs.contains(book.id),
            source: offersAdd ? store.searchedSource(for: book.sourceKey) : nil, offersLanguages: true,
            add: offersAdd ? { touched.insert($0.id); await store.add(book: $0) } : nil,
            openBook: { opened, place in
                if offersAdd { touched.insert(book.id) }
                openBook(opened, place)
            }, appeared: { lookahead.appeared($0.id) })
            .equatable()
    }

    private func header(_ title: String, id: String) -> some View {
        Text(verbatim: title)
            .font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("Honbako.Search.SourceHeader.\(id)")
    }

    @ViewBuilder private func footer(hasSources: Bool) -> some View {
        if store.isSearching {
            ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("Searching")
                .accessibilityIdentifier("Honbako.Search.Loading")
        } else if store.needsConnection {
            HonbakoImportMenu(choose: importBooks).frame(minHeight: 44)
        } else if !hasSources, let error = store.errorMessage {
            VStack(spacing: 4) {
                Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again") { store.search(query: query) }.frame(minHeight: 44)
            }
            .padding(.horizontal, 24)
        }
    }

    @ViewBuilder private var unavailable: some View {
        if store.needsConnection {
            ContentUnavailableView {
                Label("No Results", systemImage: "magnifyingglass")
            } description: {
                if HonbakoImportPlace.offered.contains(.extensions) {
                    Text("Nothing in your library matches. Import more books, or add an extension to search.")
                } else {
                    Text("Nothing in your library matches. Import more books, or connect a server to search.")
                }
            } actions: {
                HonbakoImportMenu(choose: importBooks)
            }
        } else if let error = store.errorMessage {
            ContentUnavailableView {
                Label("Search Unavailable", systemImage: Connection.now == .none ? "wifi.exclamationmark" : "exclamationmark.magnifyingglass")
            } description: { Text(error) }
            actions: { Button("Try Again") { store.search(query: query) } }
        } else {
            ContentUnavailableView.search(text: query)
        }
    }

    static func own(_ books: [HonbakoBook], without touched: Set<MangaIdentifier>, in sections: [HonbakoSearchSourceSection]) -> [HonbakoBook] {
        guard !touched.isEmpty else { return books }
        let kept = touched.intersection(sections.flatMap { $0.books.map(\.id) })
        return books.filter { !kept.contains($0.id) }
    }

    static func sections(_ sections: [HonbakoSearchSourceSection], without own: [HonbakoBook]) -> [HonbakoSearchSourceSection] {
        let shown = Set(own.map(\.id))
        guard !shown.isEmpty else { return sections }
        return sections.compactMap { section in
            let books = section.books.filter { !shown.contains($0.id) }
            return books.isEmpty ? nil : .init(sourceKey: section.sourceKey, name: section.name, books: books)
        }
    }
}
