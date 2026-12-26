import Foundation

public struct Chapter: Identifiable, Hashable, Sendable {
    public var key: String
    public var id: String { key }

    public var volumeNumber, chapterNumber: Float?
    public var title: String?
    public var language: String?
    public var scanlators: [String]?
    public var dateUploaded: Date?
    public var url: URL?
    public var thumbnail: String?
    public var locked: Bool

    public init(key: String, volumeNumber: Float? = nil, chapterNumber: Float? = nil, title: String? = nil,
                language: String? = nil, scanlators: [String]? = nil, thumbnail: String? = nil,
                url: URL? = nil, locked: Bool = false, dateUploaded: Date? = nil) {
        (self.key, self.title, self.locked) = (key, title, locked)
        (self.volumeNumber, self.chapterNumber) = (volumeNumber, chapterNumber)
        (self.language, self.scanlators, self.dateUploaded) = (language, scanlators, dateUploaded)
        (self.url, self.thumbnail) = (url, thumbnail)
    }
}

extension Chapter: Codable {
    private enum Field: String, CodingKey {
        case key, volumeNumber, chapterNumber, title, language, scanlators, dateUploaded, url, thumbnail, locked
    }

    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: Field.self)
        let uploaded: Double? = try saved.value(.dateUploaded)
        self.init(
            key: try saved.decode(String.self, forKey: .key),
            volumeNumber: try saved.value(.volumeNumber),
            chapterNumber: try saved.value(.chapterNumber),
            title: try saved.value(.title),
            language: try saved.value(.language),
            scanlators: try saved.value(.scanlators),
            thumbnail: try saved.value(.thumbnail),
            url: try saved.link(.url),
            locked: try saved.value(.locked) ?? false,
            dateUploaded: uploaded.map { Date(timeIntervalSince1970: $0) }
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var saved = encoder.container(keyedBy: Field.self)
        try saved.encode(key, forKey: .key)
        try saved.encode(locked, forKey: .locked)
        for (field, number) in [(Field.volumeNumber, volumeNumber), (.chapterNumber, chapterNumber)] {
            try saved.encodeIfPresent(number, forKey: field)
        }
        for (field, text) in [(Field.title, title), (.language, language), (.thumbnail, thumbnail)] {
            try saved.encodeIfPresent(text, forKey: field)
        }
        try saved.encodeIfPresent(scanlators, forKey: .scanlators)
        try saved.encode(dateUploaded?.timeIntervalSince1970, forKey: .dateUploaded)
        try saved.encode(url?.absoluteString, forKey: .url)
    }
}
