import Foundation

public struct Filter: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case text(placeholder: String)
        case sort([String], initial: SortChoice)
        case pickOne([Option])
        case pickAny([Option], canExclude: Bool)
    }

    public struct Option: Hashable, Identifiable, Sendable {
        public var id: String
        public var title: String

        public init(_ id: String, _ title: String) {
            self.id = id
            self.title = title
        }

        public static func named(_ titles: [String]) -> [Option] {
            titles.map { Option($0, $0) }
        }
    }

    public var id: String
    public var title: String
    public var kind: Kind

    public init(_ id: String, _ title: String, _ kind: Kind) {
        (self.id, self.title, self.kind) = (id, title, kind)
    }
}

public struct SortChoice: Hashable, Sendable {
    public var id: String
    public var index: Int
    public var ascending: Bool

    public init(id: String = "sort", index: Int, ascending: Bool) {
        self.index = index
        self.ascending = ascending
        self.id = id
    }
}

public enum FilterValue: Identifiable, Hashable, Sendable {
    case multiselect(id: String, included: [String], excluded: [String])
    case sort(SortChoice)
    case select(id: String, value: String), text(id: String, value: String)

    public var id: String {
        switch self {
        case .sort(let order): order.id
        case .text(let id, _), .select(let id, _), .multiselect(let id, _, _): id
        }
    }
}
