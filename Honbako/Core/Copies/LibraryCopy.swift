import Foundation

struct LibraryCopy: @unchecked Sendable {
    typealias Row = [String: Any]

    enum Part: String, CaseIterable, Sendable {
        case books = "manga", tags = "categories", shelf = "library"
        case history, chapters, sittings = "readingSessions", news = "updates"
        case serverSeries = "trackItems", words = "vocabulary", sources
    }

    var made: Date
    var isAutomatic = false
    var rows: [Part: [Row]] = [:]
    var settings: Row?

    init(made: Date = Date()) { self.made = made }

    init?(contentsOf address: URL) {
        guard let data = try? Data(contentsOf: address, options: .mappedIfSafe) else { return nil }
        self.init(data)
    }

    init?(_ data: Data) {
        let content = (try? PropertyListSerialization.propertyList(from: data, format: nil)) ?? (try? JSONSerialization.jsonObject(with: data))
        guard let content = content as? Row, let made = CopiedValue.date(content["date"]) else { return nil }
        self.made = made
        isAutomatic = content["automatic"] as? Bool ?? false
        settings = content["settings"] as? Row
        for part in Part.allCases {
            guard let list = content[part.rawValue] as? [Any] else { continue }
            rows[part] = list.compactMap { entry in
                (entry as? String).map { [part == .tags ? "title" : "id": $0] } ?? entry as? Row
            }
        }
        if rows.isEmpty, settings == nil { return nil }
    }

    func file() throws -> Data {
        var content: Row = ["date": made, "automatic": isAutomatic]
        content["version"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        content["settings"] = settings
        for (part, rows) in rows {
            content[part.rawValue] = part == .sources ? rows.map { $0["config"] == nil ? $0["id"] as Any : $0 } : rows
        }
        return try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0)
    }
}
