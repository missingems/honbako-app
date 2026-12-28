import CryptoKit
import Foundation
import HonbakoKit

struct ServerBook {
    let source: String, chapter: String
    var root = URL.cachesDirectory.appending(path: "ServerBooks", directoryHint: .isDirectory)

    private var folder: URL { root.child(named: source).child(named: chapter) }

    var file: URL? { folder.files.first { LocalEPUB.isEPUB($0) } }

    @concurrent func pages(version: String, fetching request: () throws -> URLRequest) async throws -> [HonbakoKit.Page] {
        let name = SHA256.hash(data: Data(version.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let file = folder.appendingPathComponent(name + ".epub")
        if !file.exists { try await fetch(request(), to: file) }
        return LocalEPUB.pages(of: file)
    }

    private func fetch(_ request: URLRequest, to file: URL) async throws {
        var request = request
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (fetched, answer): (URL, URLResponse)
        do { (fetched, answer) = try await URLSession.shared.download(for: request) } catch {
            try Task.checkCancellation()
            throw SourceError.unreachable
        }
        defer { fetched.erase() }
        switch (answer as? HTTPURLResponse)?.statusCode ?? 200 {
        case 200..<300: break
        case 401: throw SourceError.message("error.notSignedIn")
        case 403, 400: throw SourceError.message("server.noDownload")
        default: throw SourceError.message("error.unknown")
        }
        if file.exists { return }
        let book = URL.temporaryDirectory.appending(path: UUID().uuidString + ".epub")
        defer { book.erase() }
        try FileManager.default.moveItem(at: fetched, to: book)
        guard LocalEPUB(url: book) != nil else { throw SourceError.message("error.unknown") }
        folder.erase()
        folder.makeFolder()
        try FileManager.default.moveItem(at: book, to: file)
    }
}
