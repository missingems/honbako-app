import Foundation
import HonbakoKit

struct KomgaServer: Sendable {
    let account: ServerAccount

    func ask<Answer>(_ call: ServerCall, _ read: (JSON, URL) throws -> Answer) async throws -> Answer {
        let addresses = try account.addresses()
        guard let login = account.login else { throw SourceError.message("error.notSignedIn") }
        for address in addresses {
            guard let reply = await call.ask(address, as: login, patience: addresses.count > 1 ? 5 : nil) else { continue }
            account.answered(at: address)
            let said = reply.json ?? .null
            do { return try read(said, address) } catch is JSON.Missing {
                if reply.status == 401 { throw SourceError.message("error.notSignedIn") }
                throw SourceError.message(said.error.text ?? "error.unknown")
            }
        }
        throw SourceError.unreachable
    }

    @discardableResult
    func askMain(_ call: ServerCall) async throws -> JSON {
        let address = try account.address()
        guard let login = account.login else { throw ServerMemoryError.signedOut }
        guard let reply = await call.ask(address, as: login), !(502...504).contains(reply.status) else { throw SourceError.unreachable }
        if reply.status == 401 { throw ServerMemoryError.signedOut }
        return reply.json ?? .null
    }

    static func knows(_ email: String, _ password: String, at server: URL) async -> Bool {
        let me = await ServerCall("api/v2/users/me").ask(server, as: .login(email, password))?.json
        return me?.email.text == email
    }

    static func answers(at server: URL) async -> Bool {
        await ServerCall("api/v2/users/me").ask(server)?.json?.error.text == "Unauthorized"
    }
}
