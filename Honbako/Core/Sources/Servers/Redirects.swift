import Foundation

enum Redirects {
    static func stay(from start: URL?, to end: URL?) -> Bool {
        guard let start = Place(start), let end = Place(end), start.host == end.host else { return false }
        return start == end || (start.scheme == "http" && end.scheme == "https" && end.port == 443)
    }

    private struct Place: Equatable {
        let scheme, host: String, port: Int

        init?(_ url: URL?) {
            guard let scheme = url?.scheme?.lowercased(), let host = url?.host?.lowercased(),
                  let port = url?.port ?? ["http": 80, "https": 443][scheme] else { return nil }
            (self.scheme, self.host, self.port) = (scheme, host, port)
        }
    }

    static func unsigned(_ request: URLRequest, from start: URL?) -> URLRequest {
        if stay(from: start, to: request.url) { return request }
        var request = request
        for name in ["Authorization", "Cookie"] { request.setValue(nil, forHTTPHeaderField: name) }
        return request
    }

    final class AtHome: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            stay(from: response.url ?? task.currentRequest?.url, to: request.url) ? request : nil
        }
    }

    final class None: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                        newRequest _: URLRequest) async -> URLRequest? { nil }
    }

    final class Unsigned: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(OwnName.again(task.currentRequest, sentTo: request.url)
                ?? unsigned(request, from: response.url ?? task.currentRequest?.url))
        }
    }
}
