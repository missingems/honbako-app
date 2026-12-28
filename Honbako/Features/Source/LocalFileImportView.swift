import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct LocalFileImportView: View {
    static var contentTypes: [UTType] {
        UTType.types(tag: "cbz", tagClass: .filenameExtension, conformingTo: nil) + [.zip, .epub] + LocalEPUB.folderTypes
    }

    @Environment(\.dismiss) private var dismiss

    @State private var preview: PickedFile?
    @State private var draft: Draft
    @State private var selectedSeries: SavedBooks.Series?
    @State private var resolvedPreviewURL: URL?
    @State private var selectionRevision = 0
    @State private var validation: Validation?
    @State private var isUploading = false
    @State private var showNewSeries = false
    @State private var showCoverPicker = false
    @State private var chosenCover: PhotosPickerItem?
    @State private var showError = false

    init(file: PickedFile) {
        _preview = State(initialValue: file)
        _draft = State(initialValue: Draft(file: file))
    }

    var body: some View {
        NavigationStack {
            if let preview {
                details(preview)
            }
        }
        .honbakoTint()
        .interactiveDismissDisabled(isUploading)
        .alert("import.failed.title", isPresented: $showError) {
            Button("general.ok", role: .cancel) {}
        } message: {
            Text("import.failed.message")
        }
        .task(id: preview?.url) {
            guard let preview else { return }
            await preselectSeries(for: preview)
        }
    }

    private func details(_ file: PickedFile) -> some View {
        List {
            Group {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            if file.pictures.isEmpty {
                                coverImage(nil, width: 70)
                            } else {
                                ForEach(file.pictures.indices, id: \.self) { index in
                                    coverImage(file.pictures[index], width: 70)
                                }
                            }
                        }
                        .accessibilityHidden(true)

                        Text(file.name).font(.headline)
                        Text(file.kind.name)
                            .foregroundStyle(.secondary)
                        if !file.isText {
                            Text(file.pageCount == 1
                                ? NSLocalizedString("import.onePage")
                                : String(format: NSLocalizedString("import.manyPages"), file.pageCount))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    NavigationLink {
                        LocalImportSeriesPicker(selection: selectedSeries, onSelect: selectSeries)
                    } label: {
                        LabeledContent {
                            Text(selectedSeries?.title ?? NSLocalizedString("import.newSeries"))
                        } label: {
                            Text("import.series")
                        }
                    }
                } footer: {
                    Text(NSLocalizedString(selectedSeries == nil ? "import.willStartSeries" : "import.willJoinSeries"))
                }
                Section("import.chapter") {
                    TextField("import.chapterTitle", text: $draft.chapterTitle)
                    number("import.volume", $draft.volume)
                    number("import.chapter", $draft.chapter)
                    if let error = currentValidation?.chapterError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("import.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetCloseButton { dismiss() }
                    .disabled(isUploading)
            }
            ToolbarItem(placement: .confirmationAction) {
                if isUploading {
                    ProgressView()
                } else if selectedSeries == nil {
                    Button("general.continue") { showNewSeries = true }
                        .disabled(!canContinue)
                } else {
                    Button("general.import") { upload(file) }
                        .disabled(!canContinue)
                }
            }
        }
        .disabled(isUploading)
        .task(id: validationRequest) { [request = validationRequest] in
            await validate(request)
        }
        .navigationDestination(isPresented: $showNewSeries) {
            newSeriesDetails(file)
        }
    }

    private func number(_ name: LocalizedStringKey, _ text: Binding<String>) -> some View {
        LabeledContent {
            TextField(name, text: text, prompt: Text(verbatim: "–"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        } label: { Text(name) }
    }

    private func newSeriesDetails(_ file: PickedFile) -> some View {
        Form {
            Group {
                Section("import.seriesTitle") {
                    TextField("import.seriesTitle", text: $draft.seriesTitle)
                    if let error = currentValidation?.seriesError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                Section("import.cover") {
                    Button {
                        showCoverPicker = true
                    } label: {
                        HStack(spacing: 12) {
                            coverImage(draft.cover, width: 62)
                                .accessibilityHidden(true)
                            Text("import.chooseCover")
                        }
                    }
                }
                Section("import.about") {
                    TextField("import.about", text: $draft.seriesDescription, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("import.newSeries")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isUploading)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isUploading {
                    ProgressView()
                } else {
                    Button("general.import") { upload(file) }
                        .disabled(!canImportNewSeries)
                }
            }
        }
        .disabled(isUploading)
        .photosPicker(isPresented: $showCoverPicker, selection: $chosenCover, matching: .images)
        .task(id: chosenCover) {
            guard let picture = try? await chosenCover?.loadTransferable(type: Data.self), !Task.isCancelled else { return }
            draft.cover = UIImage(data: picture) ?? draft.cover
        }
        .task(id: validationRequest) { [request = validationRequest] in
            await validate(request)
        }
    }

    private func coverImage(_ cover: UIImage?, width: CGFloat) -> some View {
        Group {
            if let cover {
                Image(uiImage: cover).resizable()
            } else {
                Image("MangaPlaceholder").resizable()
            }
        }
        .scaledToFill()
        .frame(width: width, height: width * 1.45)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var validationRequest: ValidationRequest {
        ValidationRequest(
            seriesID: selectedSeries?.id,
            newSeriesID: Draft.storageID(for: draft.seriesTitle),
            volume: draft.volume,
            chapter: draft.chapter
        )
    }

    private var currentValidation: Validation? {
        guard validation?.request == validationRequest else { return nil }
        return validation
    }

    private var canContinue: Bool {
        guard let result = currentValidation else { return false }
        return preview?.url == resolvedPreviewURL && result.numbers != nil && result.chapterError == nil && !isUploading
    }

    private var canImportNewSeries: Bool {
        canContinue && currentValidation?.seriesError == nil
    }

    private func validate(_ request: ValidationRequest) async {
        let result = await check(request)
        guard !Task.isCancelled, request == validationRequest else { return }
        validation = result
    }

    private func check(_ request: ValidationRequest) async -> Validation {
        let numbers = ChapterNumbers(volume: request.volume, chapter: request.chapter)
        var chapterError: LocalizedStringKey? = numbers == nil ? "import.error.noNumber" : nil
        var seriesError: LocalizedStringKey?

        if let id = request.seriesID {
            if let numbers, await SavedBooks.ask({ $0.has(volume: numbers.volume, chapter: numbers.chapter, in: id) }) {
                chapterError = "import.error.numberTaken"
            }
        } else if request.newSeriesID.isEmpty {
            seriesError = "import.error.noSeriesTitle"
        } else if await SavedBooks.ask({ $0.has(request.newSeriesID) }) {
            seriesError = "import.error.seriesTitleTaken"
        }

        return Validation(request: request, numbers: numbers, chapterError: chapterError, seriesError: seriesError)
    }

    private func preselectSeries(for file: PickedFile) async {
        guard resolvedPreviewURL != file.url, selectionRevision == 0 else { return }
        let title = draft.seriesTitle
        let revision = selectionRevision
        let series = await SavedBooks.ask { $0.series() }
        guard !Task.isCancelled, preview?.url == file.url, revision == selectionRevision else { return }
        selectedSeries = Draft.existingSeries(for: title, in: series)
        resolvedPreviewURL = file.url
    }

    private func selectSeries(_ series: SavedBooks.Series?) {
        selectionRevision += 1
        let revision = selectionRevision
        selectedSeries = series
        resolvedPreviewURL = preview?.url
        let own = Draft(file: preview)
        (draft.volume, draft.chapter) = (own.volume, own.chapter)

        guard let series, let numbers = ChapterNumbers(volume: own.volume, chapter: own.chapter) else { return }
        Task {
            let free = await SavedBooks.ask { saved in
                saved.has(volume: numbers.volume, chapter: numbers.chapter, in: series.id) ? saved.freeNumber(in: series.id) : nil
            }
            guard let free, selectionRevision == revision, draft.volume == own.volume, draft.chapter == own.chapter else { return }
            (draft.volume, draft.chapter) = ("", Draft.numberText(free))
        }
    }

    private func upload(_ file: PickedFile) {
        guard canContinue, let result = currentValidation, result.seriesError == nil else { return }
        let id = selectedSeries?.id
        let inputs = draft
        isUploading = true

        Task {
            defer { isUploading = false }
            let confirmed = await check(result.request)
            guard let numbers = confirmed.numbers, confirmed.chapterError == nil, confirmed.seriesError == nil else {
                validation = confirmed
                return
            }
            do {
                let destination: OwnFiles.Destination = id.map { .series($0) } ?? .new(
                    inputs.seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines), about: inputs.seriesDescription, cover: inputs.cover
                )
                let series = try await OwnFiles.shared.add(file.url, to: destination, title: inputs.chapterTitle,
                                                           volume: numbers.volume, chapter: numbers.chapter)
                await OwnFiles.shared.shelve(series)
                dismiss()
            } catch {
                AppLog.problem("Local archive import failed: \(error)")
                showError = true
            }
        }
    }
}

private extension LocalFileImportView {
    struct ValidationRequest: Hashable {
        let seriesID: String?
        let newSeriesID: String
        let volume: String
        let chapter: String
    }

    struct Validation {
        let request: ValidationRequest
        let numbers: ChapterNumbers?
        let chapterError: LocalizedStringKey?
        let seriesError: LocalizedStringKey?
    }

    struct ChapterNumbers {
        let volume: Float?
        let chapter: Float?

        init?(volume: String, chapter: String) {
            let volumeText = volume.trimmingCharacters(in: .whitespacesAndNewlines)
            let chapterText = chapter.trimmingCharacters(in: .whitespacesAndNewlines)
            let volume = Self.number(volumeText)
            let chapter = Self.number(chapterText)
            guard volume != nil || chapter != nil,
                  volumeText.isEmpty || volume != nil,
                  chapterText.isEmpty || chapter != nil else { return nil }
            self.volume = volume
            self.chapter = chapter
        }

        private static func number(_ value: String) -> Float? {
            let separator = Locale.current.decimalSeparator ?? "."
            let normalized = value.replacingOccurrences(of: separator, with: ".")
            guard let number = Float(normalized), number.isFinite else { return nil }
            return number
        }
    }
}

extension LocalFileImportView {
    struct Draft {
        var chapterTitle = ""
        var seriesTitle = ""
        var seriesDescription = ""
        var cover: UIImage?
        var volume = ""
        var chapter = "1"

        init(file: PickedFile?) {
            guard let file else { return }
            chapterTitle = file.url.deletingPathExtension().lastPathComponent

            let info = file.details, name = BookName(file.name)
            let series = info?.series ?? name.series
            seriesTitle = series.isEmpty ? chapterTitle : series
            seriesDescription = info?.summary ?? ""
            cover = file.pictures.first
            volume = Self.numberText(info?.volume.map(Float.init) ?? name.volume?.first)
            chapter = Self.numberText(info?.number.flatMap(Float.init) ?? name.chapter?.first ?? (volume.isEmpty ? 1 : nil))
        }

        static func storageID(for title: String) -> String {
            title.trimmingCharacters(in: .whitespacesAndNewlines).normalized
        }

        static func existingSeries(for title: String, in series: [SavedBooks.Series]) -> SavedBooks.Series? {
            let id = storageID(for: title)
            return series.first { $0.id == id } ?? series.first { storageID(for: $0.title) == id }
        }

        static func numberText(_ number: Float?) -> String {
            guard let number, number.isFinite else { return "" }
            return number.formatted(.number.grouping(.never))
        }
    }
}

@MainActor
private struct LocalImportSeriesPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var results: [SavedBooks.Series] = []
    let selection: SavedBooks.Series?
    let onSelect: (SavedBooks.Series?) -> Void

    var body: some View {
        List {
            if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    select(nil)
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("import.newSeries")
                            Text("import.newSeries.info").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selection == nil { Image(systemName: "checkmark") }
                    }
                }
            }

            ForEach(results) { series in
                Button {
                    select(series)
                } label: {
                    HStack(spacing: 12) {
                        LinkedPicture(link: series.cover.flatMap(URL.init(string:)), size: CGSize(width: 36, height: 52))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(series.title)
                            Text(series.count == 1
                                ? NSLocalizedString("import.oneChapter")
                                : String(format: NSLocalizedString("import.manyChapters"), series.count))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selection?.id == series.id { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        .navigationTitle("import.chooseSeries")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .task(id: search) { [query = search] in
            let matches = await SavedBooks.ask { $0.series(with: query) }
            guard !Task.isCancelled, search == query else { return }
            results = matches
        }
    }

    private func select(_ series: SavedBooks.Series?) {
        onSelect(series)
        dismiss()
    }
}
