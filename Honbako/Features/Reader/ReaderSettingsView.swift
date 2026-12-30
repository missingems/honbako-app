import HonbakoKit
import SwiftUI
import UIKit

struct ReaderSettingsView: View {
    let mangaId: MangaIdentifier
    private let opened: ReaderViewController.Reader
    private let readerForMode: ((String?) -> ReaderViewController.Reader)?
    @AppStorage private var savedMode: String?
    private var reader: ReaderViewController.Reader { opened == .text ? .text : readerForMode?(savedMode) ?? opened }
    @State private var series: HonbakoReaderSeriesModel?

    @Environment(\.dismiss) private var dismiss
    @AppStorage("Reader.textReaderStyle") private var textLayout = "paged"
    @AppStorage("Reader.pagedPageOffset") private var defaultPageOffset = true
    @AppStorage private var seriesPageOffset: Bool?
    struct Panels {
        let areOn: Bool
        let toggle: () -> Void
    }
    private let panels: Panels?
    @Observable final class OpenPages {
        var areTwo = false
    }
    private let openPages: OpenPages
    @State private var requestedPro: HonbakoProFeature?

    init(mangaId: MangaIdentifier, reader: ReaderViewController.Reader,
         readerForMode: ((String?) -> ReaderViewController.Reader)? = nil,
         series: HonbakoReaderSeriesContext? = nil, panels: Panels? = nil,
         openPages: OpenPages = OpenPages()) {
        self.mangaId = mangaId
        opened = reader
        self.readerForMode = readerForMode
        _savedMode = AppStorage(ReadingMode.preferenceKey(for: mangaId))
        self.panels = panels
        self.openPages = openPages
        _series = State(initialValue: series.map(HonbakoReaderSeriesModel.init(context:)))
        _seriesPageOffset = AppStorage("Reader.pagedPageOffset.\(mangaId)")
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if reader == .paged, let panels {
                        Section {
                            Button(panels.areOn ? "Stop Panel by Panel" : "Start Panel by Panel",
                                   systemImage: "rectangle.split.2x2", action: panels.toggle)
                                .accessibilityIdentifier("Honbako.Reader.PanelByPanel")
                        }
                    }
                    if reader == .text {
                        Section { ReaderFontPicker() }
                        main
                    }
                    let mode = reader == .text ? nil : ReaderModeRow(book: mangaId)
                    if let series {
                        HonbakoReaderSeriesSections(model: series, readingMode: mode, requestPro: { requestedPro = $0 })
                    } else if let mode {
                        Section { mode }
                    }
                    if reader != .text { main }
                    Section {
                        NavigationLink("More") { more }.accessibilityIdentifier("Honbako.Reader.MoreOptions")
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoSheetPaper()
            .navigationTitle(NSLocalizedString("reader.settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton { dismiss() }
                }
            }
        }
        .sheet(item: $requestedPro) { feature in HonbakoProView(feature: feature) }
    }

    @ViewBuilder private var main: some View {
        switch reader {
        case .paged:
            Section {
                ReaderWidePagesRow()
                rotation
            }
            if openPages.areTwo {
                Section {
                    Picker(NSLocalizedString("reader.pagePairs"), selection: pageOffset) {
                        Text(verbatim: "1, 2–3, 4–5").tag(true)
                        Text(verbatim: "1–2, 3–4, 5–6").tag(false)
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("Honbako.Reader.PagePairs")
                } footer: {
                    Text(NSLocalizedString("reader.pagePairs.info")).honbakoPaperInk()
                }
            }
        case .scroll:
            Section {
                ReaderSideMarginRows()
                rotation
            }
        case .text:
            Section {
                SettingRow(setting: ReaderSettingRows.textLayout)
                if textLayout == "paged" { SettingRow(setting: ReaderSettingRows.pagesShown) }
                if GuidedPlace.Unit(rawValue: textLayout) != nil { SettingRow(setting: ReaderSettingRows.textSpeed) }
            }
            Section {
                SettingRow(setting: ReaderSettingRows.textSize)
                SettingRow(setting: ReaderSettingRows.lineSpace)
                SettingRow(setting: ReaderSettingRows.textMargins)
            }
            Section {
                SettingRow(setting: ReaderSettingRows.pageColor)
                SettingRow(setting: ReaderSettingRows.appearance)
                rotation
            }
        }
    }

    @ViewBuilder private var rotation: some View {
        if UIDevice.current.userInterfaceIdiom == .phone { SettingRow(setting: ReaderSettingRows.rotation) }
    }

    private var more: some View {
        List {
            Group {
                if reader != .text {
                    Section {
                        if reader == .paged { ReaderSharpenRow() }
                        SettingRow(setting: ReaderSettingRows.trimMargins)
                        SettingRow(setting: ReaderSettingRows.shrinkLargePages)
                    }
                }
                Section {
                    SettingRow(setting: ReaderSettingRows.animatedTurns)
                    if HonbakoWatchTurns.isOffered { SettingRow(setting: ReaderSettingRows.watchTurns) }
                    if reader != .paged { SettingRow(setting: ReaderSettingRows.hidesControls) }
                }
                if HonbakoBackSwipes.isOffered {
                    Section { SettingRow(setting: ReaderSettingRows.backSwipes) } footer: { Text(NSLocalizedString("reader.backSwipes.how")).honbakoPaperInk() }
                }
                Section {
                    if reader == .scroll {
                        SettingRow(setting: ReaderSettingRows.scrollsIntoNext)
                        SettingRow(setting: ReaderSettingRows.pagesAhead)
                    }
                    ReaderDuplicatesRow()
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("More")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var pageOffset: Binding<Bool> {
        Binding(
            get: { seriesPageOffset ?? defaultPageOffset },
            set: { value in
                seriesPageOffset = value
                NotificationCenter.default.post(name: .init("Reader.pagedPageOffset.\(mangaId)"), object: value)
            }
        )
    }
}
