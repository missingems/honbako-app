@testable import Honbako
import Combine
import Foundation
import HonbakoKit
import SwiftUI
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoSettingModelTests {
    private actor Listener: SourceProvider {
        private(set) var heard: [String] = []

        func settingChanged(notification: String) async throws { heard.append(notification) }
        func searchBooks(query _: String?, page _: Int, filters _: [FilterValue]) async throws -> BookBatch { .init(entries: []) }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails _: Bool, needsChapters _: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga _: HonbakoKit.Manga, chapter _: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }

    private let listener = Listener()
    private let source: HonbakoKit.Source

    init() {
        source = .init(key: "setting-test-\(UUID().uuidString)", name: "Test", version: 1, contentRating: .safe, provider: listener)
    }

    private func forget(_ names: String...) {
        for name in names { KeptValues()["\(source.key).\(name)"] = nil }
    }

    @Test("A setting reads its first value until it is changed, and is saved behind the source's key")
    func values() {
        defer { forget("server") }
        let model = SettingModel(setting: .init("server", control: .text(.init(.webAddress, placeholder: ""), initial: "a")), source: source)
        let text = model.value(or: "a")
        #expect(text.wrappedValue == "a")
        text.wrappedValue = ""
        #expect(text.wrappedValue.isEmpty, "Emptied is a choice too")
        text.wrappedValue = "b"
        #expect(UserDefaults.standard.string(forKey: "\(source.key).server") == "b")
    }

    @Test("Several quick changes reach the source, and the parts to load again, once")
    func announcesOnce() async throws {
        defer { forget("server") }
        let model = SettingModel(setting: .init("server", control: .toggle(), announces: "server_change", refreshes: ["listings"]), source: source)
        var refreshed = 0
        let watch = NotificationCenter.default.publisher(for: .init("refresh-listings")).sink { _ in refreshed += 1 }
        defer { watch.cancel() }
        for text in ["h", "ho", "home"] { model.value(or: "").wrappedValue = text }
        #expect(await listener.heard.isEmpty)
        let deadline = ContinuousClock.now + .seconds(5)
        while await listener.heard.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(700))
        #expect(await listener.heard == ["server_change"])
        #expect(refreshed == 1)
    }

    @Test("A setting that depends on others works only while they allow it")
    func dependencies() {
        defer { forget("server", "other") }
        let model = SettingModel(setting: .init("row", control: .toggle(), needs: "server", unless: "other"), source: source)
        let defaults = UserDefaults.standard
        #expect(!model.isUsable)
        defaults.set("https://example.invalid", forKey: "\(source.key).server")
        #expect(model.isUsable)
        defaults.set(true, forKey: "\(source.key).other")
        #expect(!model.isUsable)
        defaults.set(false, forKey: "\(source.key).other")
        #expect(model.isUsable)
        defaults.set("", forKey: "\(source.key).server")
        #expect(!model.isUsable)
    }

    @Test("Signing in keeps the account for the connector; signing out leaves nothing, an older version's cookies included")
    func signingInAndOut() {
        defer { forget("login", "login.username", "login.password", "login.keys", "login.values") }
        let store = KeptValues()
        let model = SettingModel(setting: .init("login", control: .signIn(.password())), source: source)
        #expect(!model.isSignedIn)
        model.signIn(username: "reader", password: "placeholder")
        #expect(model.isSignedIn)
        #expect(store["\(source.key).login.username"] as? String == "reader")
        #expect(store["\(source.key).login.password"] as? String == "placeholder")
        store["\(source.key).login.keys"] = ["session"]
        store["\(source.key).login.values"] = ["old"]
        model.signOut()
        #expect(!model.isSignedIn)
        for part in ["login", "login.username", "login.password", "login.keys", "login.values"] {
            #expect(store["\(source.key).\(part)"] == nil, "\(part)")
        }
    }
}
