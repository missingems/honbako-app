import Foundation

enum HonbakoProFeature: String, Identifiable {
    case noAds, offline, chapterAlerts, cloudProgress, coverDisplay, japaneseGuide, widgets
    var id: String { rawValue }
    var title: String {
        switch self {
        case .noAds: String(localized: "No Ads")
        case .widgets: String(localized: "All Widgets")
        case .offline: String(localized: "Offline Reading")
        case .chapterAlerts: String(localized: "Chapter Notifications")
        case .coverDisplay: String(localized: "Duo Cover Display")
        case .japaneseGuide: String(localized: "Japanese Reading Guide")
        case .cloudProgress: String(localized: "iCloud Sync")
        }
    }
}
