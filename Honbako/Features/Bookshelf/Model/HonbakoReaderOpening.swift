struct HonbakoReaderOpening {
    let selection: HonbakoReaderSelection
    let isFirstRead: Bool
    #if HONBAKO_EXTERNAL_SOURCES
    var automaticLanguage: String? = nil
    #endif
}
