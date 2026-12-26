enum HonbakoJapaneseOverlaySide: CaseIterable, Equatable, Sendable {
    case before
    case after

    static func preferred(for direction: HonbakoJapaneseRegion.Direction) -> [Self] {
        direction == .vertical ? [.after, .before] : [.before, .after]
    }
}
