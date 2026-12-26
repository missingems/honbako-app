import Foundation

public struct SettingSection: Hashable, Sendable {
    public var title: String
    public var note: String?
    public var rows: [Setting]

    public init(_ title: String = "", note: String? = nil, rows: [Setting]) {
        self.title = title
        self.note = note
        self.rows = rows
    }
}

public struct Setting: Hashable, Sendable {
    public var key: String
    public var title: String
    public var control: Control
    public var needs: String?
    public var unless: String?
    public var announces: String?
    public var refreshes: [String]

    public init(_ key: String, title: String = "", control: Control, needs: String? = nil, unless: String? = nil,
                announces: String? = nil, refreshes: [String] = []) {
        self.key = key
        self.title = title
        self.control = control
        (self.needs, self.unless) = (needs, unless)
        (self.announces, self.refreshes) = (announces, refreshes)
    }

    public enum Control: Hashable, Sendable {
        case toggle(note: String? = nil)
        case number(in: ClosedRange<Double>, step: Double = 1)
        case choice([Choice], initial: String? = nil)
        case text(TextField, initial: String? = nil)
        case lines(placeholder: String)
        case signIn(SignIn)

        var initial: String? {
            switch self {
            case .choice(_, let initial), .text(_, let initial): initial
            case .toggle, .number, .lines, .signIn: nil
            }
        }
    }

    public struct Choice: Hashable, Sendable {
        public var value: String
        public var title: String

        public init(_ value: String, _ title: String? = nil) {
            self.value = value
            self.title = title ?? value
        }
    }

    public struct TextField: Hashable, Sendable {
        public enum Kind: Hashable, Sendable {
            case name, webAddress, code
        }

        public var kind: Kind
        public var placeholder: String

        public init(_ kind: Kind, placeholder: String) {
            self.kind = kind
            self.placeholder = placeholder
        }
    }

    public enum SignIn: Hashable, Sendable {
        case password(byEmail: Bool = false)
        case page(URL)
    }
}
