@testable import Honbako
import Foundation
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoReaderSettingsContractTests {
    @Test("The names, which are saved and copied and double as notifications")
    func names() {
        #expect(Choices.pageSizing.key == "Reader.pageSizing")
        #expect(Choices.hasPaperTexture.key == "Reader.paperTexture")
        #expect(Choices.paperTextureStrength.key == "Reader.paperTextureStrength")
        #expect(Choices.readsInPrivate.key == "General.incognitoMode")
        #expect(Choices.syncsWithICloud.key == "General.icloudSync")
        #expect([Choices.tellsOfNewChapters.key, Choices.looksForChapters.key, Choices.looksOnWiFiOnly.key, Choices.looksForDetailsToo.key,
                 Choices.booksNotLookedAt.key, Choices.reopensFinishedChapter.key] == [
            "Library.notifyNewChapters", "Library.updateInterval", "Library.updateOnlyOnWifi", "Library.refreshMetadata",
            "Library.skipTitles", "Library.resumeLastOpenedChapter"
        ])
        #expect([Choices.savesOnWiFiOnly.key, Choices.savesInBackground.key, Choices.savesPagesTogether.key, Choices.savesAsArchive.key,
                 Choices.clearsFinishedChapters.key] == [
            "Library.downloadOnlyOnWifi", "Downloads.background", "Downloads.parallel", "Downloads.compress", "Library.deleteDownloadAfterReading"
        ])
        #expect([Choices.sourcesOff.key, Choices.sourcesOnTop.key] == ["Browse.disabledSources", "Browse.pinnedList"])
        #expect([AppNotes.iCloudIsThere.key, AppNotes.isLookingForChapters.key, AppNotes.lastLookForChapters.key] == [
            "Flag.isiCloudAvailable", "Flag.libraryRefreshInProgress", "Library.lastUpdated"
        ])
    }

    @Test("What those who only know the name read until something is chosen")
    func registered() {
        let registered = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
        let expected: [String: NSObject] = [
            "Reader.pageSizing": "fit" as NSString, "Reader.paperTexture": true as NSNumber, "Reader.paperTextureStrength": "medium" as NSString,
            "Reader.textReaderStyle": "paged" as NSString, "Reader.pagesToPreload": 4 as NSNumber, "Reader.disableDoubleTap": true as NSNumber,
            "Reader.downsampleImages": false as NSNumber, "Reader.cropBorders": false as NSNumber,
            "Library.updateInterval": "daily" as NSString, "Library.updateOnlyOnWifi": true as NSNumber, "General.icloudSync": true as NSNumber
        ]
        for (key, value) in expected { #expect(registered[key] as? NSObject == value, "\(key)") }
    }

    @Test("Enum raw values are the stored strings")
    func rawValues() {
        #expect(ReaderPageSizing.allCases.map(\.rawValue) == ["fit", "fill"])
        #expect(ReaderPaperTextureStrength.allCases.map(\.rawValue) == ["light", "medium", "strong"])
    }

    @Test("Saved values are read back; one that can't be read counts as none")
    func storedValues() {
        withOverrides(["Reader.pageSizing": "fill", "Reader.paperTexture": false, "Reader.paperTextureStrength": "light"]) {
            #expect(Choices.pageSizing.value == .fill)
            #expect(!Choices.hasPaperTexture.value)
            #expect(Choices.paperTextureStrength.value == .light)
        }
        withOverrides(["Reader.pageSizing": "FIT", "Reader.paperTexture": "yes", "Reader.paperTextureStrength": "bogus"]) {
            #expect(Choices.pageSizing.value == .fit)
            #expect(Choices.hasPaperTexture.value)
            #expect(Choices.paperTextureStrength.value == .medium)
        }
        withOverrides(["Reader.paperTexture": 0]) { #expect(!Choices.hasPaperTexture.value) }
    }

    @Test("Each kind of value is saved as something simpler, and forgotten again")
    func kinds() {
        let mark = "Honbako.ChoiceTest.\(UUID().uuidString)", defaults = UserDefaults.standard
        let day = Choice(mark + ".day", Date.distantPast), names = Choice<Set<String>>(mark + ".names"), text = Choice<String?>(mark + ".text")
        let strength = Choice(mark + ".strength", ReaderPaperTextureStrength.medium)
        day.value = Date(timeIntervalSince1970: 12.5)
        names.value = ["b", "a"]
        text.value = "x"
        strength.value = .strong
        #expect(defaults.double(forKey: day.key) == 12.5 && day.value == Date(timeIntervalSince1970: 12.5))
        #expect(defaults.stringArray(forKey: names.key) == ["a", "b"] && names.value == ["a", "b"])
        #expect(text.value == "x")
        #expect(defaults.string(forKey: strength.key) == "strong")
        text.value = nil
        #expect(defaults.object(forKey: text.key) == nil)
        for key in [day.key, names.key, strength.key] { defaults.removeObject(forKey: key) }
        #expect(day.value == .distantPast && names.value.isEmpty && strength.value == .medium)
    }

    @Test("Reader settings are copied with the library")
    func copied() {
        for key in [Choices.pageSizing.key, Choices.hasPaperTexture.key, "Reader.readingMode"] { #expect(CopiedSettings.belongs(key, sources: [])) }
    }

    @Test("Reading mode raw values match the stored series viewer (1 rtl, 2 ltr, 3 vertical, 4 webtoon)")
    func readingModeRawValues() {
        #expect(ReadingMode.rtl.rawValue == 1)
        #expect(ReadingMode.ltr.rawValue == 2)
        #expect(ReadingMode.vertical.rawValue == 3)
        #expect(ReadingMode.webtoon.rawValue == 4)
        #expect(ReadingMode.continuous.rawValue == 5)
        #expect(ReadingMode(rawValue: 0) == nil, "Stored viewer 0 (unknown) has no reading mode")
        #expect(ReadingMode(rawValue: -1) == nil, "A missing series (-1) has no reading mode")
        #expect(ReadingMode(rawValue: 6) == nil)
    }

    @Test("Reading mode string names", arguments: [
        ("rtl", ReadingMode.rtl), ("ltr", .ltr), ("vertical", .vertical), ("webtoon", .webtoon), ("continuous", .continuous)
    ])
    func readingModeNames(name: String, mode: ReadingMode) {
        #expect(ReadingMode(name) == mode)
    }

    @Test("Other strings, including the stored scroll, auto and default choices, are not reading modes")
    func readingModeRejectedNames() {
        for name in ["scroll", "auto", "default", "", "reader.mode.rightToLeft", "Webtoon", " rtl"] {
            #expect(ReadingMode(name) == nil, "\(name)")
        }
    }

    private func withOverrides(_ values: [String: Any], _ body: () -> Void) {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(saved.merging(values) { _, new in new }, forName: UserDefaults.argumentDomain)
        body()
    }
}
