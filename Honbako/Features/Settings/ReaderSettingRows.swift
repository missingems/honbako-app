import HonbakoKit
import SwiftUI

@MainActor
enum ReaderSettingRows {
    static let rotation = row("orientation", "reader.rotation", .choice([
        .init("device", "general.automatic"), .init("portrait", "general.portrait"), .init("landscape", "general.landscape"),
    ]))

    static let trimMargins = row("cropBorders", "reader.trimMargins", .toggle())
    static let shrinkLargePages = row("downsampleImages", "reader.shrinkLargeImages", .toggle())
    static let animatedTurns = row("animatePageTransitions", "reader.animatedTurns", .toggle())
    static let watchTurns = Setting(HonbakoWatchTurns.setting, title: "reader.watchTurns", control: .toggle(),
                                    announces: HonbakoWatchTurns.setting)
    static let backSwipes = Setting(HonbakoBackSwipes.setting, title: "reader.backSwipes", control: .toggle(),
                                    announces: HonbakoBackSwipes.setting)
    static let hidesControls = row("hideBarsOnSwipe", "reader.hideControls", .toggle())

    static let scrollsIntoNext = row("verticalInfiniteScroll", "reader.scrollIntoNext", .toggle())
    static let pagesAhead = row("pagesToPreload", "reader.pagesAhead", .number(in: 1...10))

    static let textSize = row("textFontSize", "reader.text.size", .number(in: 12...32, step: 2))
    static let lineSpace = row("textLineSpacing", "reader.text.lineSpace", .number(in: 0...24, step: 2))
    static let textMargins = row("textHorizontalPadding", "reader.text.sideSpace", .number(in: 8...48, step: 4))
    static let pageColor = Setting(ReadingPaper.setting, title: "reader.text.color",
                                   control: .choice(ReadingPaper.allCases.map { .init($0.rawValue, $0.title) }),
                                   announces: ReadingPaper.setting)
    static let appearance = Setting(ReadingPaper.dayOrNight, title: "reader.text.lightOrDark", control: .choice([
        .init("system", "general.automatic"), .init("light", "reader.text.light"), .init("dark", "reader.text.dark"),
    ]), announces: ReadingPaper.setting)
    static let textLayout = row("textReaderStyle", "reader.text.movement", .choice([
        .init("paged", "reader.text.pages"), .init("scroll", "reader.text.scrolling"),
        .init("sentence", "reader.text.bySentence"), .init("word", "reader.text.byWord"),
    ]))
    static let textSpeed = row("textWordsPerMinute", "reader.text.speed", .number(in: 100...600, step: 25))
    static let pagesShown = row("pagedPageLayout", "reader.text.pagesShown", .choice([
        .init("auto", "general.automatic"), .init("single", "reader.text.onePage"), .init("double", "reader.text.twoPages"),
    ]))

    private static func row(_ name: String, _ title: String, _ control: Setting.Control) -> Setting {
        .init("Reader." + name, title: title, control: control)
    }
}

enum ReaderPreferences {
    static func save(_ values: KeyValuePairs<String, Any>) {
        let defaults = UserDefaults.standard
        for (name, value) in values { defaults.set(value, forKey: "Reader." + name) }
        for (name, _) in values {
            let key = "Reader." + name
            NotificationCenter.default.post(name: .init(key), object: defaults.object(forKey: key))
        }
    }
}

struct ReaderModeRow: View {
    let key: String
    @AppStorage private var saved: String?

    init(book: MangaIdentifier) {
        key = ReadingMode.preferenceKey(for: book)
        _saved = AppStorage(ReadingMode.preferenceKey(for: book))
    }

    var body: some View {
        Picker(NSLocalizedString("reader.readingMode"), selection: Binding {
            ReadingMode.choice(saved: saved)
        } set: { name in
            saved = name == "default" ? nil : name
            NotificationCenter.default.post(name: .init(key), object: nil)
        }) {
            ForEach(ReadingMode.choices, id: \.name) { Text(NSLocalizedString($0.title)).tag($0.name) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("Honbako.Reader.ReadingMode")
    }
}

struct ReaderWidePagesRow: View {
    @AppStorage("Reader.splitWideImages") private var splits = false
    @AppStorage("Reader.reverseSplitOrder") private var swaps = false

    private enum Choice { case whole, split, swapped }

    var body: some View {
        Picker(NSLocalizedString("reader.splitWidePages"), selection: Binding { splits ? swaps ? Choice.swapped : .split : .whole } set: {
            ReaderPreferences.save($0 == .whole ? ["splitWideImages": false] : ["reverseSplitOrder": $0 == .swapped, "splitWideImages": true])
        }) {
            Text(NSLocalizedString("reader.widePages.whole")).tag(Choice.whole)
            Text(NSLocalizedString("reader.widePages.split")).tag(Choice.split)
            Text(NSLocalizedString("reader.swapHalves")).tag(Choice.swapped)
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("Honbako.Reader.WidePages")
    }
}

struct ReaderSideMarginRows: View {
    @AppStorage("Reader.pillarbox") private var isOn = false
    @AppStorage("Reader.pillarboxAmount") private var amount = 15
    @AppStorage("Reader.pillarboxOrientation") private var orientation = "both"

    var body: some View {
        Stepper(value: Binding { isOn ? amount : 0 } set: { step in
            let percent = !isOn && step > 0 ? max(amount, step) : step
            ReaderPreferences.save(percent == 0 ? ["pillarbox": false] : ["pillarboxAmount": percent, "pillarbox": true])
        }, in: 0...95, step: 5) {
            LabeledContent(NSLocalizedString("reader.sideSpace")) {
                (isOn ? Text(Double(amount) / 100, format: .percent) : Text("Off")).honbakoPaperInk().monospacedDigit()
            }
        }
        .accessibilityIdentifier("Honbako.Reader.SideMargins")
        if isOn {
            Picker(NSLocalizedString("reader.sideSpace.rotation"), selection: Binding { orientation } set: {
                ReaderPreferences.save(["pillarboxOrientation": $0])
            }) {
                Text(NSLocalizedString("reader.sideSpace.always")).tag("both")
                Text(NSLocalizedString("reader.sideSpace.portrait")).tag("portrait")
                Text(NSLocalizedString("reader.sideSpace.landscape")).tag("landscape")
            }
            .pickerStyle(.menu)
        }
    }
}

struct ReaderSharpenRow: View {
    @AppStorage(HonbakoSharperPictures.setting) private var isOn = false
    @ObservedObject private var model = HonbakoSharpeningModel.shared

    var body: some View {
        Toggle(isOn: Binding { isOn } set: {
            ReaderPreferences.save(["sharpenPages": $0])
            if $0 { model.fetch() }
        }) {
            Text(NSLocalizedString("reader.sharpenPages"))
            if isOn, model.isDownloading { Text(NSLocalizedString("reader.sharpenPages.downloading")).honbakoPaperInk() }
        }
        .accessibilityIdentifier("Honbako.Reader.SharpenPages")
    }
}

struct ReaderDuplicatesRow: View {
    @AppStorage("Reader.skipDuplicateChapters") private var skips = true

    var body: some View {
        Toggle(NSLocalizedString("reader.skipOtherVersions"), isOn: Binding { skips } set: {
            ReaderPreferences.save(["skipDuplicateChapters": $0, "markDuplicateChapters": $0])
        })
    }
}
