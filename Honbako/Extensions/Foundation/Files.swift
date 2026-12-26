import CryptoKit
import Foundation

extension URL {
    private var manager: FileManager { .default }

    var exists: Bool { manager.fileExists(atPath: path) }
    var isDirectory: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false }

    var files: [URL] { files(hidden: false) }

    func files(hidden: Bool) -> [URL] {
        (try? manager.contentsOfDirectory(at: self, includingPropertiesForKeys: nil, options: hidden ? [] : .skipsHiddenFiles)) ?? []
    }

    var filesNewestFirst: [URL] {
        let written = files(hidden: true).map { file in
            (file, when: (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
        return written.sorted { $0.when > $1.when }.map(\.0)
    }

    func erase() { try? manager.removeItem(at: self) }
    func makeFolder() { try? manager.createDirectory(at: self, withIntermediateDirectories: true) }

    func child(named name: String) -> URL { appendingPathComponent(name.asFileName) }
}

extension String {
    private static let neverInFileNames = CharacterSet(charactersIn: ":/").union(.newlines).union(.illegalCharacters).union(.controlCharacters)

    var asFileName: String {
        let name = String(String.UnicodeScalarView(unicodeScalars.filter { !Self.neverInFileNames.contains($0) }))
        if ["", ".", ".."].contains(name) { return "_" }
        guard name.utf16.count > 250 else { return name }
        var start = name.prefix(160)
        while start.utf16.count > 160 { start.removeLast() }
        return start + "-" + SHA256.hash(data: Data(utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
