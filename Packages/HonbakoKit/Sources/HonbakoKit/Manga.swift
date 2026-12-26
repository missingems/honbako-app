import Foundation

public struct Manga: Hashable, Sendable {
    public var sourceKey, key: String

    public var title: String
    public var description: String?
    public var cover: String?
    public var authors, artists, tags: [String]?
    public var url: URL?

    public var status: PublishingStatus, contentRating: ContentRating, viewer: Viewer, updateStrategy: UpdateStrategy
    public var nextUpdateTime: Int?, chapters: [Chapter]?

    public init(sourceKey: String, key: String, title: String, description: String? = nil, cover: String? = nil,
                authors: [String]? = nil, artists: [String]? = nil, tags: [String]? = nil, url: URL? = nil,
                chapters: [Chapter]? = nil, viewer: Viewer = .unknown, contentRating: ContentRating = .unknown,
                status: PublishingStatus = .unknown, nextUpdateTime: Int? = nil, updateStrategy: UpdateStrategy = .always) {
        (self.sourceKey, self.key, self.title) = (sourceKey, key, title)
        (self.description, self.cover, self.url) = (description, cover, url)
        (self.authors, self.artists, self.tags) = (authors, artists, tags)
        (self.status, self.contentRating) = (status, contentRating)
        (self.viewer, self.updateStrategy) = (viewer, updateStrategy)
        (self.nextUpdateTime, self.chapters) = (nextUpdateTime, chapters)
    }

    public func filled(from news: Manga) -> Manga {
        var book = self
        func take<Value>(_ field: WritableKeyPath<Manga, Value>, unless saysNothing: (Value) -> Bool) {
            let value = news[keyPath: field]
            if !saysNothing(value) { book[keyPath: field] = value }
        }
        take(\.title) { $0.isEmpty }
        for field in [\Manga.cover, \.description] { take(field) { $0?.isEmpty ?? true } }
        for field in [\Manga.authors, \.artists, \.tags] { take(field) { $0?.isEmpty ?? true } }
        take(\.chapters) { $0?.isEmpty ?? true }
        take(\.url) { $0 == nil }
        take(\.nextUpdateTime) { $0 == nil }
        take(\.status) { $0 == .unknown }
        take(\.contentRating) { $0 == .unknown }
        take(\.viewer) { $0 == .unknown }
        take(\.updateStrategy) { $0 == .always }
        return book
    }
}

public enum PublishingStatus: UInt8, CaseIterable, Codable, Sendable {
    case unknown, ongoing, completed, cancelled, hiatus
}

public enum ContentRating: UInt8, CaseIterable, Codable, Sendable {
    case unknown, safe, suggestive, nsfw
}

public enum Viewer: UInt8, CaseIterable, Codable, Sendable {
    case unknown, leftToRight, rightToLeft, vertical, webtoon
}

public enum UpdateStrategy: UInt8, CaseIterable, Codable, Sendable {
    case always, never
}

extension Manga: Codable {
    private enum Field: String, CodingKey {
        case sourceKey, key, title, description, cover, authors, artists, tags, url
        case status, contentRating, viewer, updateStrategy, nextUpdateTime, chapters
    }

    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: Field.self)
        self.init(
            sourceKey: (try? saved.decode(String.self, forKey: .sourceKey)) ?? "",
            key: try saved.decode(String.self, forKey: .key),
            title: try saved.value(.title) ?? "",
            description: try saved.value(.description),
            cover: try saved.value(.cover),
            authors: try saved.value(.authors),
            artists: try saved.value(.artists),
            tags: try saved.value(.tags),
            url: try saved.link(.url),
            chapters: try saved.value(.chapters),
            viewer: try saved.choice(.viewer) ?? .unknown,
            contentRating: try saved.choice(.contentRating) ?? .unknown,
            status: try saved.choice(.status) ?? .unknown,
            nextUpdateTime: try saved.value(.nextUpdateTime),
            updateStrategy: try saved.choice(.updateStrategy) ?? .always
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var saved = encoder.container(keyedBy: Field.self)
        for (field, text) in [(Field.sourceKey, sourceKey), (.key, key), (.title, title)] {
            try saved.encode(text, forKey: field)
        }
        for (field, text) in [(Field.cover, cover), (.description, description)] {
            try saved.encodeIfPresent(text, forKey: field)
        }
        for (field, names) in [(Field.authors, authors), (.artists, artists), (.tags, tags)] {
            try saved.encodeIfPresent(names, forKey: field)
        }
        for (field, number) in [(Field.status, status.rawValue), (.contentRating, contentRating.rawValue),
                                (.viewer, viewer.rawValue), (.updateStrategy, updateStrategy.rawValue)] {
            try saved.encode(number, forKey: field)
        }
        try saved.encode(url?.absoluteString, forKey: .url)
        try saved.encodeIfPresent(nextUpdateTime, forKey: .nextUpdateTime)
        try saved.encodeIfPresent(chapters, forKey: .chapters)
    }
}

extension KeyedDecodingContainer {
    func value<Value: Decodable>(_ field: Key) throws -> Value? {
        try decodeIfPresent(Value.self, forKey: field)
    }

    func link(_ field: Key) throws -> URL? {
        let address: String? = try value(field)
        return address.flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }

    func choice<Choice: RawRepresentable<UInt8>>(_ field: Key) throws -> Choice? {
        let number: Int? = try value(field)
        return number.flatMap(UInt8.init(exactly:)).flatMap(Choice.init(rawValue:))
    }
}
