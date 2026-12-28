@testable import Honbako
import Foundation
import HonbakoKit
import Testing

struct HonbakoPersonalServerTests {
    private func addresses(_ typed: String) -> [String] { ServerSetup.addresses(from: typed).map(\.shown) }

    @Test("An address without a scheme is tried over https, and over http only at home")
    func schemes() {
        #expect(addresses(" 192.168.1.20:25600 ") == ["https://192.168.1.20:25600", "http://192.168.1.20:25600"])
        #expect(addresses("shelf.local/komga/") == ["https://shelf.local/komga", "http://shelf.local/komga"])
        #expect(addresses("nas:5000") == ["https://nas:5000", "http://nas:5000"])
        #expect(addresses("books.example.com") == ["https://books.example.com"], "A password never goes over the internet unprotected by itself")
        #expect(addresses("http://books.example.com") == ["http://books.example.com"], "What the reader typed is kept")
        #expect(addresses("").isEmpty)
        #expect(addresses("ftp://shelf.local").isEmpty)
    }

    @Test("Only addresses of a home or private network count as at home")
    func home() {
        for host in ["localhost", "nas", "shelf.local", "10.0.0.2", "172.16.0.1", "172.31.9.9", "192.168.0.4", "127.0.0.1", "100.100.1.1",
                     "nas.lan", "komga.fritz.box", "server.home.arpa", "nas.tailnet.ts.net", "fd00::5", "[fe80::1]", "::1"] {
            #expect(ServerSetup.isAtHome(host), "\(host)")
        }
        for host in ["example.com", "172.32.0.1", "203.0.113.5", "100.128.0.1", "10.example.com", "192.168.1.1.example.com", "[2001:db8::1]", "lan.example.com", "fd.example.com"] {
            #expect(!ServerSetup.isAtHome(host), "\(host)")
        }
    }

    @Test("A second server of a kind gets a number") @MainActor
    func names() {
        #expect(HonbakoServerForm.name(for: "Komga", besides: []) == "Komga")
        #expect(HonbakoServerForm.name(for: "Komga", besides: ["Komga", "Komga 2"]) == "Komga 3")
    }

    @Test("A refused sign-in is told apart from a server that doesn't answer")
    func states() {
        #expect(HonbakoServerState(SourceError.message("error.notSignedIn")) == .signedOut)
        #expect(HonbakoServerState(SourceError.message("Forbidden")) == .signedOut)
        #expect(HonbakoServerState(SourceError.unreachable) == .silent)
        #expect(HonbakoServerState(SourceError.message("Not Found")) == .silent)
        #expect(HonbakoServerState(URLError(.timedOut)) == .silent)
        #expect(HonbakoServerState.connected.problem == nil && HonbakoServerState.checking.problem == nil)
        #expect(HonbakoServerState.silent.problem != nil && HonbakoServerState.signedOut.problem != nil)
    }

    @Test("A server is named by its address without the scheme", arguments: [
        ("http://192.168.1.20:25600", "192.168.1.20:25600"), ("https://books.example.com/", "books.example.com"),
        ("https://example.com/komga", "example.com/komga"), ("nas", "nas"),
    ])
    func host(typed: String, shown: String) {
        let account = ServerAccount(key: "komga.host-test")
        defer { UserDefaults.standard.removeObject(forKey: account.key + ".server") }
        UserDefaults.standard.set(typed, forKey: account.key + ".server")
        #expect(account.host == shown)
    }

    @Test("A server that was removed leaves no problem behind") @MainActor
    func forgotten() {
        let status = ServerSyncStatus.shared, key = "komga.forgotten-test"
        defer { UserDefaults.standard.removeObject(forKey: key + ".server") }
        UserDefaults.standard.set("http://nas:1", forKey: key + ".server")
        status.failed(key, URLError(.timedOut))
        #expect(status.problems[key] != nil)
        status.forget(key)
        #expect(status.problems[key] == nil && status.lastAnswer[key] == nil)
        UserDefaults.standard.removeObject(forKey: key + ".server")
        status.failed(key, URLError(.timedOut))
        #expect(status.problems[key] == nil)
    }

    @Test("A server's page lists what is being read from it, the latest first") @MainActor
    func reading() {
        func book(_ name: String, from source: String = "komga.home", read: TimeInterval?, finished: Bool = false) -> HonbakoBook {
            .init(manga: .init(sourceKey: source, key: name, title: name), isInLibrary: true,
                  lastRead: read.map(Date.init(timeIntervalSince1970:)), finishedReadingAt: finished ? Date() : nil)
        }
        let library = [book("a", read: 10), book("b", read: 30), book("c", read: nil), book("d", read: 40, finished: true),
                       book("e", from: "komga.other", read: 50), book("f", read: 20), book("g", read: 5), book("h", read: 4)]
        #expect(HonbakoServerBooksSection.reading(library, on: "komga.home").map(\.title) == ["b", "f", "a", "g"])
        let brought = [book("x", from: "suwayomi.home.src.12", read: 1)]
        #expect(HonbakoServerBooksSection.reading(brought, on: "suwayomi.home").map(\.title) == ["x"])
    }
}
