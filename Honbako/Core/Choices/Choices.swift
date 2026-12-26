import Foundation

enum Choices {
    static let readsInPrivate = Choice("General.incognitoMode", false)
    static let pageSizing = Choice("Reader.pageSizing", ReaderPageSizing.fit)
    static let hasPaperTexture = Choice("Reader.paperTexture", true)
    static let paperTextureStrength = Choice("Reader.paperTextureStrength", ReaderPaperTextureStrength.medium)
    static let reopensFinishedChapter = Choice("Library.resumeLastOpenedChapter", false)

    static let tellsOfNewChapters = Choice("Library.notifyNewChapters", false)
    static let looksForChapters = Choice("Library.updateInterval", "daily")
    static let looksOnWiFiOnly = Choice("Library.updateOnlyOnWifi", true)
    static let looksForDetailsToo = Choice("Library.refreshMetadata", false)
    static let booksNotLookedAt = Choice<[String]>("Library.skipTitles")

    static let savesOnWiFiOnly = Choice("Library.downloadOnlyOnWifi", false)
    static let savesInBackground = Choice("Downloads.background", true)
    static let savesPagesTogether = Choice("Downloads.parallel", true)
    static let savesAsArchive = Choice("Downloads.compress", true)
    static let clearsFinishedChapters = Choice("Library.deleteDownloadAfterReading", false)

    static let sourcesOff = Choice<Set<String>>("Browse.disabledSources")
    static let sourcesOnTop = Choice<[String]>("Browse.pinnedList")

    static let syncsWithICloud = Choice("General.icloudSync", true)

    static func introduce(to defaults: UserDefaults = .standard) {
        for choice in [readsInPrivate, hasPaperTexture, reopensFinishedChapter, tellsOfNewChapters, looksOnWiFiOnly, looksForDetailsToo,
                       savesOnWiFiOnly, savesInBackground, savesPagesTogether, savesAsArchive, clearsFinishedChapters, syncsWithICloud] {
            choice.introduce(to: defaults)
        }
        pageSizing.introduce(to: defaults)
        paperTextureStrength.introduce(to: defaults)
        looksForChapters.introduce(to: defaults)
    }
}

enum ReaderPageSizing: String, CaseIterable, Sendable { case fit, fill }

enum ReaderPaperTextureStrength: String, CaseIterable, Sendable { case light, medium, strong }

enum AppNotes {
    static let lastVersion = Choice<String?>("Flag.currentVersion")
    static let iCloudIsThere = Choice("Flag.isiCloudAvailable", false)
    static let isLookingForChapters = Choice("Flag.libraryRefreshInProgress", false)
    static let lastLookForChapters = Choice("Library.lastUpdated", Date.distantPast)
}
