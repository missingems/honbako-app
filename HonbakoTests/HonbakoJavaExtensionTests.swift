@testable import Honbako
import HonbakoKit
import Foundation
import Testing

struct HonbakoJavaExtensionTests {
    private func object(_ request: JavaBridgeRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
    }

    @Test("The bridge reads \"page\" as a listing page number or as a page record")
    func pageEncoding() throws {
        var listing = JavaBridgeRequest(operation: "popular", extensionPath: "/x.jar")
        listing.sourceId = "8"
        listing.listingPage = 2
        let listingJSON = try object(listing)
        #expect(listingJSON["page"] as? Int == 2)
        #expect(listingJSON["sourceId"] as? String == "8")
        #expect(listingJSON["query"] == nil)

        var image = JavaBridgeRequest(operation: "imageRequest", extensionPath: "/x.jar")
        image.listingPage = 2
        image.page = .init(index: 3, url: "/chapter/1", imageUrl: nil)
        let page = try #require(try object(image)["page"] as? [String: Any])
        #expect(page["index"] as? Int == 3)
        #expect(page["url"] as? String == "/chapter/1")
        #expect(page["imageUrl"] == nil)
    }

    @Test("A many-language package shows the languages you read; a single-language one shows everything")
    func visibleSources() {
        func source(_ id: String, _ language: String) -> JavaBridge.Source {
            .init(id: id, name: "S\(id)", language: language, supportsLatest: true, baseUrl: nil, headers: nil)
        }
        func installed(_ language: String, _ sources: [JavaBridge.Source]) -> InstalledJavaExtension {
            .init(packageName: "eu.kanade.tachiyomi.extension.\(language).test", name: "Test", versionName: "1.6.1",
                  versionCode: 1, language: language, isNsfw: false, iconURL: nil, repositoryURL: nil, sources: sources)
        }
        let multi = installed("all", [source("1", "en"), source("2", "fr"), source("3", "zh-Hans"), source("4", "es")])
        #expect(JavaExtensionSources.visible(multi, preferredLanguages: ["fr-FR"]).map(\.id) == ["1", "2"])
        #expect(JavaExtensionSources.visible(multi, preferredLanguages: ["zh-Hans-CN"]).map(\.id) == ["1", "3"])
        let french = installed("fr", [source("5", "fr")])
        #expect(JavaExtensionSources.visible(french, preferredLanguages: ["en"]).map(\.id) == ["5"])
        let mislabelled = installed("fr", [source("6", "en"), source("7", "fr"), source("8", "es"), source("9", "de")])
        #expect(JavaExtensionSources.visible(mislabelled, preferredLanguages: ["en"]).map(\.id) == ["6", "7"])
    }

    @Test("One list for every repository: an extension offered twice is there once, from where it was installed")
    @MainActor func oneListForAllRepositories() async throws {
        func repository(_ name: String) -> JavaExtensionRepositories.Repository {
            .init(indexURL: URL(string: "https://\(name).example/index.min.json")!, name: name)
        }
        func offer(_ id: String, _ version: Int64, from: JavaExtensionRepositories.Repository, warning: Int64 = 1) -> JavaExtensionRepositories.Offer {
            .init(package: .init(name: id, packageName: id, extensionLib: "1.4", versionCode: version, versionName: "\(version)", language: "en",
                                 contentWarning: warning, iconURL: nil, artifacts: [], sources: []), repository: from)
        }
        let one = repository("one"), two = repository("two")
        #expect(HonbakoDeviceExtensions.chosen([offer("a", 1, from: one), offer("a", 2, from: two)], installedFrom: nil)?.repository == two)
        #expect(HonbakoDeviceExtensions.chosen([offer("a", 1, from: one), offer("a", 2, from: two)], installedFrom: one.indexURL)?.repository == one)
        let extensions = HonbakoDeviceExtensions(fixed: [one: [offer("a", 1, from: one), offer("b", 1, from: one, warning: 3)], two: [offer("a", 2, from: two)]])
        await extensions.reload()
        #expect(extensions.shown("", showsAdult: true).filter { !$0.isInstalled }.map(\.id) == ["a", "b"])
        #expect(extensions.shown("", showsAdult: false).filter { !$0.isInstalled }.map(\.id) == ["a"])
        #expect(extensions.hidesMatches("b", showsAdult: false) && !extensions.hidesMatches("a", showsAdult: false))
    }

    @Test("Installed sources are keyed by their source ID")
    func sourceKeys() {
        let source = HonbakoKit.Source.javaExtension(
            .init(packageName: "eu.kanade.tachiyomi.extension.all.examplecomics", name: "Example Comics", versionName: "1.6.3",
                  versionCode: 106003, language: "all", isNsfw: true, iconURL: nil, repositoryURL: nil, sources: []),
            source: .init(id: "2522335540328470744", name: "Example Comics", language: "en", supportsLatest: false,
                          baseUrl: "https://www.comics.example", headers: ["Referer": "https://www.comics.example/"]))
        #expect(source.key == "java.2522335540328470744")
        #expect(JavaExtensionSources.isJavaKey(source.key))
        #expect(source.languages == ["en"])
        #expect(source.contentRating == .containsNsfw)
    }
}
