struct EditedKeys: OptionSet {
    let rawValue: Int32

    static let title = Self(rawValue: 1 << 0), authors = Self(rawValue: 1 << 1), artists = Self(rawValue: 1 << 2)
    static let description = Self(rawValue: 1 << 3), tags = Self(rawValue: 1 << 4), cover = Self(rawValue: 1 << 5)
    static let url = Self(rawValue: 1 << 6), status = Self(rawValue: 1 << 7), contentRating = Self(rawValue: 1 << 8)
    static let viewer = Self(rawValue: 1 << 9), neverUpdate = Self(rawValue: 1 << 10)
}
