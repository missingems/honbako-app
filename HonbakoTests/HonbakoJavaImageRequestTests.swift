import Foundation
@testable import Honbako
import Testing

@Suite struct HonbakoJavaImageRequestTests {
    @Test("An extension's Host header is left out; its other headers are kept")
    func hostHeaderIsDropped() {
        let request = JavaExtensionRunner.urlRequest(
            url: "https://images-b.example/series/0100-001.png",
            headers: ["host": "images-a.example", "Referer": "https://site.example/", "User-Agent": "Test"]
        )
        #expect(request.url?.host() == "images-b.example")
        #expect(request.value(forHTTPHeaderField: "Host") == nil)
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://site.example/")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Test")
    }

    @Test("Image hosts are compared without regard to case, and relative URLs have none")
    func imageHostKeys() {
        #expect(JavaExtensionRunner.imageHost("https://Images-A.Example/a.png") == "images-a.example")
        #expect(JavaExtensionRunner.imageHost("https://images-a.example/b.png")
            != JavaExtensionRunner.imageHost("https://images-b.example/b.png"))
        #expect(JavaExtensionRunner.imageHost("/relative/a.png") == nil)
    }
}
