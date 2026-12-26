import Foundation

enum HonbakoBookFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case epub
    case cbz
    case zip
    case server
    case online

    var id: String { rawValue }

    var title: String {
        switch self {
        case .epub: "EPUB"
        case .cbz: "CBZ"
        case .zip: "ZIP"
        case .server: String(localized: "Media Servers")
        case .online: String(localized: "Online Sources")
        }
    }

    var systemImage: String {
        switch self {
        case .epub: "book.closed"
        case .cbz: "photo.stack"
        case .zip: "doc.zipper"
        case .server: "server.rack"
        case .online: "globe"
        }
    }

    init?(fileName: String) {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "epub": self = .epub
        case "cbz": self = .cbz
        case "zip": self = .zip
        default: return nil
        }
    }

    static func formats(sourceKey: String, fileNames: [String]) -> Set<Self> {
        if sourceKey == FilesSource.key { return Set(fileNames.compactMap(Self.init(fileName:))) }
        if sourceKey.hasPrefix(KomgaSource.sourceKeyPrefix) || sourceKey.hasPrefix(KavitaSource.sourceKeyPrefix) {
            return [.server]
        }
        return [.online]
    }

    static func available(in books: [HonbakoBook]) -> [Self] {
        let present = books.reduce(into: Set<Self>()) { $0.formUnion($1.formats) }
        return allCases.filter(present.contains)
    }
}

extension Array where Element == HonbakoBook {
    func filtered(by format: HonbakoBookFormat?) -> [HonbakoBook] {
        guard let format else { return self }
        return filter { $0.formats.contains(format) }
    }
}

enum HonbakoLibraryFormatFilter {
    static let storageKey = "Honbako.Library.formatFilter"
}

enum HonbakoLibrarySort: String, CaseIterable, Identifiable {
    case newChapters = ""
    case recentlyRead

    static let storageKey = "Honbako.Library.sort"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newChapters: String(localized: "Latest Update")
        case .recentlyRead: String(localized: "Last Read")
        }
    }

    var systemImage: String {
        switch self {
        case .newChapters: "sparkles"
        case .recentlyRead: "clock"
        }
    }
}
