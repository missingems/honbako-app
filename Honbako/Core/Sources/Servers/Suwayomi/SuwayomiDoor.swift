import Foundation

struct SuwayomiDoor: Sendable {
    enum Lock: String, Sendable { case none, basic, form, tokens }

    struct Keys: Sendable {
        var cookie, token, refreshToken: String?

        func keep(in account: ServerAccount) {
            if let cookie { account[.cookie] = cookie }
            if let token { account[.token] = token }
            if let refreshToken { account[.refreshToken] = refreshToken }
        }
    }

    private let root: URL
    private let session: URLSession?

    init?(_ server: URL, session: URLSession? = nil) {
        guard let root = ServerAddress(server.absoluteString)?.url else { return nil }
        (self.root, self.session) = (root, session)
    }

    func lock() async -> Lock? {
        guard let front = await knock(request(to: "")) else { return nil }
        switch front.status {
        case 401: return .basic
        case 300..<400: return front.headers.value(forHTTPHeaderField: "Location")?.contains("/login.html") == true ? .form : nil
        case 200..<300, 404:
            let question = SuwayomiServer.Question("query AUTH_MODE { settings { authMode } }", name: "AUTH_MODE")
            guard let answer = await ask(question) else { return nil }
            if answer.said.data.settings.authMode == "NONE" { return Lock.none }
            return (front.status == 404 ? answer.isShut && answer.isShutByServer : answer.isShut) ? .tokens : nil
        default: return nil
        }
    }

    func enter(as username: String, _ password: String) async -> Keys? {
        switch await lock() {
        case .none?: return Keys()
        case .basic?:
            var request = request(to: "")
            ServerPass.login(username, password).sign(&request)
            let reply = await ServerCall.Reply(to: request, in: session ?? .shared, following: Redirects.AtHome())
            return reply.map { 200..<300 ~= $0.status } == true ? Keys() : nil
        case .form?: return await cookie(for: username, password).map { Keys(cookie: $0) }
        case .tokens?:
            let question = SuwayomiServer.Question("""
                mutation HonbakoSignIn($name: String!, $secret: String!) {
                  login(input: {username: $name, password: $secret}) { refreshToken accessToken }
                }
                """, about: ["name": .text(username), "secret": .text(password)], name: "HonbakoSignIn")
            guard let given = await ask(question)?.said.data.login, let token = given.accessToken.text,
                  let refresh = given.refreshToken.text else { return nil }
            return Keys(token: token, refreshToken: refresh)
        case nil: return nil
        }
    }

    func cookie(for username: String, _ password: String) async -> String? {
        var form = request(to: "login.html")
        form.httpMethod = "POST"
        form.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        form.httpBody = Data(ServerCall.written(["user": username, "pass": password]).utf8)
        guard let reply = await knock(form), reply.status == 303, let next = reply.headers.value(forHTTPHeaderField: "Location"),
              let target = URL(string: next, relativeTo: root)?.absoluteString, ServerAddress(target)?.url == root,
              let fields = reply.headers.allHeaderFields as? [String: String], let page = form.url else { return nil }
        return HTTPCookie.requestHeaderFields(with: HTTPCookie.cookies(withResponseHeaderFields: fields, for: page))["Cookie"]
    }

    private func request(to page: String) -> URLRequest {
        var request = URLRequest(url: root.appending(path: page))
        if page.isEmpty { request = URLRequest(url: root) }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

    private func ask(_ question: SuwayomiServer.Question) async -> SuwayomiAnswer? {
        let answer = await SuwayomiAnswer(to: question, at: root, in: session ?? .shared)
        return answer.flatMap { 200..<300 ~= $0.status ? $0 : nil }
    }

    private func knock(_ request: URLRequest) async -> ServerCall.Reply? {
        if let session { return await ServerCall.Reply(to: request, in: session, following: Redirects.None()) }
        let passing = URLSession(configuration: .ephemeral)
        defer { passing.finishTasksAndInvalidate() }
        return await ServerCall.Reply(to: request, in: passing, following: Redirects.None())
    }
}
