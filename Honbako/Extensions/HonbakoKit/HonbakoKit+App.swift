import Foundation
import HonbakoKit

extension HonbakoKit.Source {
    func imageRequest(for url: URL, context: PageContext?) async -> URLRequest {
        if let request = try? await preparedImageRequest(for: url, context: context) { return request }
        return await completed(URLRequest(url: url))
    }

    func preparedImageRequest(for url: URL, context: PageContext?) async throws -> URLRequest {
        await completed(try await pictureRequest(url: url.absoluteString, context: context))
    }

    private func completed(_ request: URLRequest) async -> URLRequest {
        var request = request
        #if HONBAKO_APP && HONBAKO_JAVA_EXTENSIONS
        if JavaExtensionConfigStore.shared.current.blocksSite(request.url) { return URLRequest(url: URL(string: "about:blank")!) }
        #endif
        if OwnName.isWanted(by: request.url) {
            request.setValue(OwnName.value, forHTTPHeaderField: OwnName.header)
        } else if request.value(forHTTPHeaderField: OwnName.header) == nil {
            await request.setValue(UserAgentProvider.shared.getUserAgent(), forHTTPHeaderField: OwnName.header)
        }
        if let destination = request.url, let cookies = HTTPCookieStorage.shared.cookies(for: destination),
           let stored = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"], !stored.isEmpty {
            let cookie = [stored, request.value(forHTTPHeaderField: "Cookie")].compactMap(\.self).joined(separator: "; ")
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        return request
    }
}

extension HonbakoKit.Manga {
    var identifier: MangaIdentifier { .init(sourceKey: sourceKey, mangaKey: key) }

    func isLocal() -> Bool { sourceKey == FilesSource.key }
}

extension HonbakoKit.ContentRating {
    var title: String {
        switch self {
        case .unknown: NSLocalizedString("general.unknown")
        case .safe: NSLocalizedString("rating.everyone")
        case .suggestive: NSLocalizedString("rating.someMature")
        case .nsfw: NSLocalizedString("rating.adults")
        }
    }
}
