import Foundation
import ZIPFoundation

enum ReaderTextContents {
    struct Part: Equatable, Sendable {
        let title: String
        let markdown: String
    }

    private static let marker = "\u{1E}"

    static func encode(_ parts: [Part]) -> String {
        parts.map { part in
            let title = part.title.replacingOccurrences(of: marker, with: "")
                .split(whereSeparator: \.isNewline).joined(separator: " ")
            return marker + title + "\n\n" + part.markdown.replacingOccurrences(of: marker, with: "")
        }.joined(separator: "\n\n")
    }

    static func decode(_ text: String) -> [Part]? {
        guard text.hasPrefix(marker) else { return nil }
        let parts = text.components(separatedBy: marker).dropFirst().map { chunk -> Part in
            let lines = chunk.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let title = lines.first.map(String.init) ?? ""
            let markdown = lines.count > 1 ? String(lines[1]) : ""
            return Part(title: title, markdown: markdown.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parts.isEmpty ? nil : parts
    }

    static func plain(_ text: String) -> String {
        decode(text).map { $0.map(\.markdown).filter { !$0.isEmpty }.joined(separator: "\n\n") } ?? text
    }
}

extension ChapterPage {
    private static let mostWriting: UInt64 = 250 << 20

    func writing() -> String? {
        switch content {
        case .written(let words): return words
        case .packed(let name, let file):
            var words = Data()
            guard file.isFileURL, let book = try? Archive(url: file, accessMode: .read) as Archive,
                  let part = book[name], part.uncompressedSize <= Self.mostWriting,
                  (try? book.extract(part) { words.append($0) }) != nil else { return nil }
            return String(data: words, encoding: .utf8)
        default: return nil
        }
    }
}
