import Foundation
import HonbakoKit

struct SuwayomiServer: Sendable {
    let account: ServerAccount
    var agreed: URL?

    init(_ key: String, agreed: URL? = nil) { (account, self.agreed) = (ServerAccount(key: key), agreed) }

    struct Question: Sendable {
        let text: String
        var about: JSON?
        var name: String?

        init(_ text: String, about: JSON? = nil, name: String? = nil) { (self.text, self.about, self.name) = (text, about, name) }

        var call: ServerCall {
            var body: [String: JSON] = ["query": .text(text)]
            body["variables"] = about
            body["operationName"] = name.map(JSON.text)
            return ServerCall(.post, "api/graphql", telling: .fields(body))
        }
    }

    func address() throws(SourceError) -> URL {
        let address = try account.address()
        guard agreed == nil || agreed == address else { throw .message("The approved server address changed.") }
        return address
    }

    var pass: ServerPass? {
        func kept(_ secret: ServerAccount.Secret) -> String? { account[secret].flatMap { $0.isEmpty ? nil : $0 } }
        if let cookie = kept(.cookie) { return .cookie(cookie) }
        if let token = kept(.token) { return .token(token) }
        guard let username = kept(.username), let password = kept(.password) else { return nil }
        return .login(username, password)
    }

    func ask<Answer>(_ question: Question, _ read: (JSON, URL) throws -> Answer) async throws -> Answer {
        let server = try address()
        let answer = try await tell(question)
        do { return try read(answer.said.data, server) } catch let missing as JSON.Missing {
            throw answer.refusal.map(SourceError.message) ?? missing
        }
    }

    @discardableResult
    func tell(_ question: Question) async throws -> SuwayomiAnswer {
        let server = try address(), used = pass
        func once(_ pass: ServerPass?) async throws -> SuwayomiAnswer {
            guard let answer = await SuwayomiAnswer(to: question, at: server, as: pass) else { throw SourceError.unreachable }
            return answer
        }
        let answer = try await once(used)
        guard answer.isShut else { return answer }
        if let renewed = await renew(used, at: server) {
            let answer = try await once(renewed)
            if !answer.isShut { return answer }
        }
        throw SourceError.message("error.notSignedIn")
    }

    private func renew(_ used: ServerPass?, at server: URL) async -> ServerPass? {
        if let refresh = account[.refreshToken], !refresh.isEmpty {
            let question = Question("""
                mutation HonbakoRenewToken($token: String!) {
                  refreshToken(input: {refreshToken: $token}) { accessToken }
                }
                """, about: ["token": .text(refresh)], name: "HonbakoRenewToken")
            guard let token = await SuwayomiAnswer(to: question, at: server, as: used)?.said.data.refreshToken.accessToken.text else { return nil }
            account[.token] = token
            if case .cookie = used { account.forget(.cookie) }
            return .token(token)
        }
        guard case .cookie = used, case .login(let username, let password)? = account.login, !username.isEmpty, !password.isEmpty,
              let cookie = await SuwayomiDoor(server)?.cookie(for: username, password) else { return nil }
        account[.cookie] = cookie
        return .cookie(cookie)
    }

    func pages(of chapter: String) async throws -> [HonbakoKit.Page] {
        guard let id = Int(chapter) else { throw SourceError.message("error.invalidItem") }
        let question = Question("""
            mutation HonbakoChapterPages($chapter: Int!) { fetchChapterPages(input: {chapterId: $chapter}) { pages } }
            """, about: ["chapter": .int(id)])
        return try await ask(question) { said, server in
            try said.fetchChapterPages.pages.needs(\.list).compactMap { page in
                URL(string: try page.needs(\.text), relativeTo: server).map { HonbakoKit.Page(.at($0.absoluteURL)) }
            }
        }
    }

    func picture(_ link: String) throws -> URLRequest {
        var request = try ServerCall.picture(link, as: pass)
        request.httpShouldHandleCookies = false
        return request
    }
}

struct SuwayomiAnswer: Sendable {
    let said: JSON, status: Int

    init(_ data: Data, status: Int = 200) {
        said = JSON(data) ?? JSON(Self.mended(data)) ?? .null
        self.status = status
    }

    private static func mended(_ data: Data) -> Data {
        var isText = false, isEscaped = false
        return data.reduce(into: Data()) { mended, byte in
            switch byte {
            case UInt8(ascii: "\n") where isText: mended += Data("\\n".utf8)
            case UInt8(ascii: "\r") where isText: mended += Data("\\r".utf8)
            case UInt8(ascii: "\t") where isText: mended += Data("\\t".utf8)
            default: mended.append(byte)
            }
            if byte == UInt8(ascii: "\""), !isEscaped { isText.toggle() }
            isEscaped = byte == UInt8(ascii: "\\") && !isEscaped
        }
    }

    init?(to question: SuwayomiServer.Question, at server: URL, as pass: ServerPass? = nil, in session: URLSession = .shared) async {
        guard var request = try? question.call.request(to: server, as: pass) else { return nil }
        request.httpShouldHandleCookies = false
        guard let reply = await ServerCall.Reply(to: request, in: session, following: Redirects.AtHome()) else { return nil }
        self.init(reply.data, status: reply.status)
    }

    private var errors: [String] { (said.errors.list ?? []).compactMap(\.message.text) }

    var isShut: Bool { errors.contains { $0.localizedCaseInsensitiveContains("unauthorized") } }
    var isShutByServer: Bool { errors.contains { $0.contains("UnauthorizedException") } }

    var refusal: String? {
        guard var line = errors.first?.prefix(while: { !$0.isNewline }) else { return nil }
        if let path = line.range(of: " : ", options: .backwards) { line = line[path.upperBound...] }
        let words = line.replacing("\t", with: " ").trimmingCharacters(in: .whitespaces)
        if words.localizedCaseInsensitiveContains("cloudflare") {
            return String(localized: "This site’s security check blocked your server, so it can’t be read there.")
        }
        return words.isEmpty ? nil : words
    }
}
