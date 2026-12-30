import Foundation

enum HonbakoDefaults {
    static let freeSyncMigrationKey = "Honbako.iCloud.FreeSyncMigration.v1"

    static func register(in defaults: UserDefaults = .standard,
                         cloudNote: Bool = NSUbiquitousKeyValueStore.default.bool(forKey: HonbakoCloudSyncAccess.keptKey)) {
        HonbakoLanguagePreferenceCleanup.removeAbandoned(in: defaults)
        HonbakoCloudSyncAccess.settle(in: defaults, hadHonbako: defaults.bool(forKey: freeSyncMigrationKey), cloudNote: cloudNote)
        if !defaults.bool(forKey: freeSyncMigrationKey) {
            defaults.set(true, forKey: "General.icloudSync")
            defaults.set(true, forKey: freeSyncMigrationKey)
        }
        Choices.introduce(to: defaults)
        defaults.register(defaults: [
            HonbakoLibraryPreferences.hideFinishedBooksKey: false,
            "Reader.readingMode": "auto",
            "Reader.orientation": "device",
            "Reader.pagedPageLayout": "auto",
            "Reader.pagedPageOffset": true,
            "Reader.pagesToPreload": 4,
            "Reader.animatePageTransitions": true,
            HonbakoWatchTurns.setting: true,
            HonbakoBackSwipes.setting: false,
            "Reader.tapZones": "disabled",
            "Reader.disableDoubleTap": true,
            "Reader.hideBarsOnSwipe": false,
            "Reader.liveText": false,
            "Reader.cropBorders": false,
            "Reader.downsampleImages": false,
            "Reader.sharpenPages": false,
            "Reader.splitWideImages": false,
            "Reader.reverseSplitOrder": false,
            "Reader.skipDuplicateChapters": true,
            "Reader.markDuplicateChapters": true,
            "Reader.verticalInfiniteScroll": true,
            "Reader.pillarbox": false,
            "Reader.pillarboxAmount": 15,
            "Reader.pillarboxOrientation": "both",
            "Reader.textReaderStyle": "paged",
            "Reader.textWordsPerMinute": 250,
            "Reader.textFontFamily": ReaderTextFont.serif,
            "Reader.textFontSize": 18,
            "Reader.textLineSpacing": 8,
            "Reader.textHorizontalPadding": 24,
            "Reader.textTheme": "default",
            "Reader.textAppearance": "system"
        ])
    }
}
