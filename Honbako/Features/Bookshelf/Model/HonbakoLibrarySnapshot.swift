struct HonbakoLibrarySnapshot: Sendable {
    let saved: [HonbakoBook]
    let recent: [HonbakoBook]
    var userTags: [String] = []
}
