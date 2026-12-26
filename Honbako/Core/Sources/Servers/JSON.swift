import Foundation

@dynamicMemberLookup
enum JSON: Equatable, Sendable {
    case null, flag(Bool), number(Double), text(String), list([JSON]), fields([String: JSON])

    struct Missing: Error { let what: String }

    subscript(dynamicMember name: String) -> JSON { self[name] }

    subscript(name: String) -> JSON {
        if case .fields(let fields) = self { fields[name] ?? .null } else { .null }
    }

    var text: String? { if case .text(let text) = self { text } else { nil } }
    var flag: Bool? { if case .flag(let flag) = self { flag } else { nil } }
    var number: Double? { if case .number(let number) = self { number } else { nil } }
    var float: Float? { number.map(Float.init) }
    var int: Int? { number.flatMap(Int.init(exactly:)) }
    var list: [JSON]? { if case .list(let list) = self { list } else { nil } }
    var isNull: Bool { self == .null }

    var words: String? { text.flatMap { $0.isEmpty ? nil : $0 } }
    var texts: [String] { (list ?? []).compactMap(\.text) }

    func needs<Value>(_ path: KeyPath<JSON, Value?>) throws -> Value {
        guard let value = self[keyPath: path] else { throw Missing(what: "\(path)") }
        return value
    }

    func reading<Value: Decodable>(_ type: Value.Type = Value.self) throws -> Value {
        guard let value = try? JSONDecoder().decode(type, from: written) else { throw Missing(what: "\(type)") }
        return value
    }

    init?(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return nil }
        self.init(object: object)
    }

    private init(object: Any) {
        self = switch object {
        case let text as String: .text(text)
        case let number as NSNumber: CFGetTypeID(number) == CFBooleanGetTypeID() ? .flag(number.boolValue) : .number(number.doubleValue)
        case let list as [Any]: .list(list.map(JSON.init(object:)))
        case let fields as [String: Any]: .fields(fields.mapValues(JSON.init(object:)))
        default: .null
        }
    }

    var written: Data {
        (try? JSONSerialization.data(withJSONObject: object, options: .fragmentsAllowed)) ?? Data("{}".utf8)
    }

    private var object: Any {
        switch self {
        case .null: NSNull()
        case .flag(let flag): flag
        case .number(let number): Int(exactly: number) ?? number as Any
        case .text(let text): text
        case .list(let list): list.map(\.object)
        case .fields(let fields): fields.mapValues(\.object)
        }
    }

    static func int(_ value: Int) -> JSON { .number(Double(value)) }
    static func texts(_ texts: some Sequence<String>) -> JSON { .list(texts.map(JSON.text)) }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
                ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral text: String) { self = .text(text) }
    init(booleanLiteral flag: Bool) { self = .flag(flag) }
    init(integerLiteral number: Int) { self = .int(number) }
    init(arrayLiteral list: JSON...) { self = .list(list) }
    init(dictionaryLiteral fields: (String, JSON)...) { self = .fields(Dictionary(fields) { _, last in last }) }
}
