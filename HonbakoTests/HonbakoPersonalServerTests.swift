@testable import Honbako
import Foundation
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
        #expect(HonbakoPersonalServerView.name(for: "Komga", besides: []) == "Komga")
        #expect(HonbakoPersonalServerView.name(for: "Komga", besides: ["Komga", "Komga 2"]) == "Komga 3")
    }
}
