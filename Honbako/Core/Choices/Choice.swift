import Foundation

struct Choice<Value: Sendable>: Sendable {
    let key: String
    let usual: Value

    private let read: @Sendable (Any) -> Value?
    private let write: @Sendable (Value) -> Any?

    init(_ key: String, _ usual: Value, read: @escaping @Sendable (Any) -> Value?, write: @escaping @Sendable (Value) -> Any?) {
        (self.key, self.usual, self.read, self.write) = (key, usual, read, write)
    }

    var value: Value {
        get { UserDefaults.standard.object(forKey: key).flatMap(read) ?? usual }
        nonmutating set { UserDefaults.standard.set(write(newValue), forKey: key) }
    }

    func forget() { UserDefaults.standard.removeObject(forKey: key) }

    func introduce(to defaults: UserDefaults = .standard) {
        if let plain = write(usual) { defaults.register(defaults: [key: plain]) }
    }
}

extension Choice where Value == Bool {
    init(_ key: String, _ usual: Bool) {
        self.init(key, usual, read: { ($0 as? NSNumber)?.boolValue }, write: { $0 })
    }
}

extension Choice where Value == String {
    init(_ key: String, _ usual: String) { self.init(key, usual, read: { $0 as? String }, write: { $0 }) }
}

extension Choice where Value == String? {
    init(_ key: String) { self.init(key, nil, read: { $0 as? String }, write: { $0 }) }
}

extension Choice where Value == [String] {
    init(_ key: String) { self.init(key, [], read: { $0 as? [String] }, write: { $0 }) }
}

extension Choice where Value == Set<String> {
    init(_ key: String) { self.init(key, [], read: { ($0 as? [String]).map(Set.init) }, write: { $0.sorted() }) }
}

extension Choice where Value == Date {
    init(_ key: String, _ usual: Date) {
        self.init(key, usual, read: { ($0 as? Double).map(Date.init(timeIntervalSince1970:)) }, write: { $0.timeIntervalSince1970 })
    }
}

extension Choice where Value: RawRepresentable, Value.RawValue == String {
    init(_ key: String, _ usual: Value) {
        self.init(key, usual, read: { ($0 as? String).flatMap(Value.init(rawValue:)) }, write: { $0.rawValue })
    }
}
