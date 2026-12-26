import Foundation

extension URL {
    private static let documentsScheme = "aidoku-image"

    var isDocumentsLink: Bool { scheme == Self.documentsScheme }

    func documentsFile() -> URL? {
        guard isDocumentsLink, let link = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        let documents = URL.documentsDirectory
        let file = documents.appendingPathComponent((link.host ?? "") + link.path)
        return file.path(inside: documents) == nil ? nil : file.standardizedFileURL
    }

    func documentsLink() -> URL? {
        guard isFileURL, let path = path(inside: URL.documentsDirectory) else { return nil }
        var link = URLComponents()
        (link.scheme, link.host, link.path) = (Self.documentsScheme, "", "/" + path)
        return link.url
    }

    func path(inside folder: URL) -> String? {
        let (parts, start) = (plainPath, folder.plainPath)
        guard parts.count > start.count, parts.starts(with: start) else { return nil }
        return parts[start.count...].joined(separator: "/")
    }

    private var plainPath: [String] {
        let parts = standardizedFileURL.pathComponents
        return Array(parts.dropFirst(parts.dropFirst().first == "private" ? 2 : 1))
    }

    var domain: String? {
        guard let host = host(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst("www.".count)) : host
    }
}
