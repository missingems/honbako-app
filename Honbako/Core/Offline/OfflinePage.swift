import Foundation
import HonbakoKit
import ImageIO
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

struct OfflinePage: Sendable {
    let bytes: Data
    let kind: String
    let note: String?

    static let noteEnding = ".desc.txt"

    enum Trouble: Error {
        case notAPage
        case refused(Int)
    }

    init(_ page: HonbakoKit.Page, from source: HonbakoKit.Source) async throws {
        switch page.leaf {
        case let .written(words): (bytes, kind) = (Data(words.utf8), "txt")
        case let .drawn(picture):
            guard let png = picture.pngData() else { throw Trouble.notAPage }
            (bytes, kind) = (png, "png")
        case let .packed(path, url): (bytes, kind) = (try Self.unpacked(path, from: url), (path as NSString).pathExtension.lowercased())
        case let .at(url, _) where url.isFileURL: (bytes, kind) = (try Data(contentsOf: url), url.pathExtension.lowercased())
        case let .at(url, _) where url.scheme == "data":
            guard let picture = Self.inlined(url) else { throw Trouble.notAPage }
            (bytes, kind) = (picture, "png")
        case let .at(url, context):
            let (answer, response) = try await Self.fetch(await source.imageRequest(for: url, context: context))
            guard Self.couldBePicture(answer, sentAs: response.mimeType) else { throw Trouble.notAPage }
            (bytes, kind) = (answer, Self.kind(of: response))
        }
        guard BookFile.pictureKinds.contains(kind) || BookFile.textKinds.contains(kind)
        else { throw Trouble.notAPage }
        note = page.note
    }

    static func name(_ number: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(0, 3 - digits.count)) + digits
    }

    func write(as number: Int, in folder: URL) throws {
        let file = folder.appendingPathComponent(Self.name(number))
        try bytes.write(to: file.appendingPathExtension(kind), options: .withoutOverwriting)
        if let note { try? Data(note.utf8).write(to: folder.appendingPathComponent(Self.name(number) + Self.noteEnding)) }
    }

    static func couldBePicture(_ data: Data, sentAs type: String?) -> Bool {
        guard let first = data.first else { return false }
        let type = type?.lowercased() ?? ""
        let looksWritten = type.hasPrefix("text/") || type.hasSuffix("json") || type.hasSuffix("xml") || first == UInt8(ascii: "<")
        guard looksWritten else { return true }
        guard let picture = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(picture) > 0 else { return false }
        return CGImageSourceCopyPropertiesAtIndex(picture, 0, nil) != nil
    }

    static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var tries = 0
        while true {
            try Task.checkCancellation()
            var trouble: any Error = Trouble.notAPage
            var wait = Double(1 << tries)
            do {
                let (data, response) = try await URLSession.shared.data(for: request, delegate: Redirects.Unsigned())
                guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return (data, response) }
                trouble = Trouble.refused(http.statusCode)
                guard http.statusCode == 429 || http.statusCode / 100 == 5 else { throw trouble }
                if let asked = HonbakoAutomationRateLimit.retryAfter(http.value(forHTTPHeaderField: "Retry-After"), now: Date()) {
                    wait = min(60, max(0, asked))
                }
            } catch let refusal as Trouble {
                throw refusal
            } catch {
                trouble = error
            }
            tries += 1
            guard tries < 4 else { throw trouble }
            try await Task.sleep(for: .seconds(wait))
        }
    }

    private static func unpacked(_ path: String, from url: URL) throws -> Data {
        let archive: Archive = try Archive(url: url, accessMode: .read)
        guard let entry = archive[path], entry.type == .file else { throw Trouble.notAPage }
        var bytes = Data()
        _ = try archive.extract(entry) { bytes.append($0) }
        return bytes
    }

    private static func inlined(_ url: URL) -> Data? {
        let halves = url.absoluteString.split(separator: ",", maxSplits: 1)
        guard halves.count == 2, halves[0].hasSuffix(";base64") else { return nil }
        return halves[1].removingPercentEncoding.flatMap { Data(base64Encoded: $0) }
    }

    private static func kind(of response: URLResponse) -> String {
        let name = response.suggestedFilename ?? response.url?.lastPathComponent ?? ""
        let candidates = [(name as NSString).pathExtension.lowercased(),
                          response.mimeType.flatMap { UTType(mimeType: $0)?.preferredFilenameExtension }]
        return candidates.compactMap { $0 }.first(where: BookFile.pictureKinds.contains) ?? "png"
    }
}
