import Foundation

enum SavedCovers {
    private static let failedKey = "Honbako.LocalCoverRepair.Failed"

    static func mend(making: Bool = true) {
        guard SeriesFolder.all.files.contains(where: \.isDirectory) else { return }
        let saved = SavedBooks(), defaults = UserDefaults.standard
        let failedBefore = defaults.dictionary(forKey: failedKey) as? [String: String] ?? [:]
        var failed = failedBefore, found: [String: String] = [:]
        for series in saved.series() {
            if let cover = series.cover, isGood(cover) { continue }
            let folder = SeriesFolder(SeriesFolder.all.appendingPathComponent(SeriesFolder.name(for: series.id), isDirectory: true))
            var file = series.cover.flatMap(URL.init(string:)).flatMap { $0.isFileURL && $0.exists ? $0 : nil } ?? folder.cover
            if file == nil, making {
                let source = folder.coverSource
                if failed[series.id] == source { continue }
                file = folder.makeCover()
                failed[series.id] = file == nil ? source : nil
            }
            found[series.id] = file?.documentsLink()?.absoluteString
        }
        if failed != failedBefore { defaults.set(failed.isEmpty ? nil : failed, forKey: failedKey) }
        if !found.isEmpty { saved.correct(covers: found) }
    }

    private static func isGood(_ cover: String) -> Bool {
        guard let link = URL(string: cover) else { return true }
        return link.documentsFile()?.exists ?? !(link.isFileURL || link.isDocumentsLink)
    }
}
