import Foundation
import HonbakoKit

struct ServerCall: Sendable {
    enum Method: String, Sendable { case get, post, put, patch, delete }

    let path: String
    var method = Method.get
    var query: KeyValuePairs<String, String> = [:]
    var body: JSON?

    init(_ path: String, _ query: KeyValuePairs<String, String> = [:]) { (self.path, self.query) = (path, query) }

    init(_ method: Method, _ path: String, _ query: KeyValuePairs<String, String> = [:], telling body: JSON? = nil) {
        (self.method, self.path, self.query, self.body) = (method, path, query, body)
    }

    func request(to server: URL, as pass: ServerPass? = nil) throws(SourceError) -> URLRequest {
        let question = query.isEmpty ? "" : "?" + Self.written(query)
        guard let url = URL(string: path + question, relativeTo: server)?.absoluteURL else { throw .message("error.invalidAddress") }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue.uppercased()
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body.written
        }
        pass?.sign(&request)
        return request
    }

    func ask(_ server: URL, as pass: ServerPass? = nil, patience: TimeInterval? = nil) async -> Reply? {
        guard var request = try? request(to: server, as: pass) else { return nil }
        if let patience { request.timeoutInterval = patience }
        return await Reply(to: request)
    }

    struct Reply: Sendable {
        let status: Int, data: Data, headers: HTTPURLResponse
        var json: JSON? { JSON(data) }

        init?(to request: URLRequest, in session: URLSession = .shared, following: (any URLSessionTaskDelegate)? = nil) async {
            guard let (data, headers) = try? await session.data(for: request, delegate: following),
                  let headers = headers as? HTTPURLResponse else { return nil }
            (self.data, self.headers, status) = (data, headers, headers.statusCode)
        }
    }

    static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: plain) ?? text
    }

    static func written(_ query: KeyValuePairs<String, String>) -> String {
        query.map { escaped($0.key) + "=" + escaped($0.value) }.joined(separator: "&")
    }

    private static let plain: CharacterSet = {
        var plain = CharacterSet(charactersIn: "-._~")
        for range in [UnicodeScalar("a")..."z", "A"..."Z", "0"..."9"] { plain.insert(charactersIn: range) }
        return plain
    }()

    static func picture(_ link: String, as pass: ServerPass? = nil) throws -> URLRequest {
        guard !link.isEmpty, let url = URL(string: link) else { throw SourceError.message("error.invalidAddress") }
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        pass?.sign(&request)
        return request
    }
}

enum ServerTime {
    static func read(_ text: String?) -> Date {
        guard let text else { return .distantPast }
        let parts = text.split(separator: "T", omittingEmptySubsequences: false)
        guard let day = numbers(parts[0], "-", [4, 2, 2]) else { return .distantPast }
        var moment = DateComponents(calendar: utc, year: day[0], month: day[1], day: day[2])
        var fraction = 0.0
        if parts.count == 2 {
            var clock = parts[1]
            if clock.hasSuffix("Z") { clock.removeLast() }
            let pieces = clock.split(separator: ".", omittingEmptySubsequences: false)
            guard let time = numbers(pieces[0], ":", [2, 2, 2]) else { return .distantPast }
            (moment.hour, moment.minute, moment.second) = (time[0], time[1], time[2])
            if pieces.count == 2, (1...9).contains(pieces[1].count), pieces[1].allSatisfy(isDigit) {
                fraction = Double("0." + pieces[1]) ?? 0
            } else if pieces.count > 1 {
                return .distantPast
            }
        } else if parts.count > 2 {
            return .distantPast
        }
        guard moment.isValidDate, let date = moment.date else { return .distantPast }
        return date.addingTimeInterval(fraction)
    }

    static func stamp(_ text: String?) -> Date? {
        text.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 > 10_000_000_000 ? $0 / 1000 : $0) }
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private static func isDigit(_ character: Character) -> Bool { ("0"..."9").contains(character) }

    private static func numbers(_ text: Substring, _ mark: Character, _ lengths: [Int]) -> [Int]? {
        let parts = text.split(separator: mark, omittingEmptySubsequences: false)
        guard parts.map(\.count) == lengths, parts.allSatisfy({ $0.allSatisfy(isDigit) }) else { return nil }
        return parts.compactMap { Int($0) }
    }
}
