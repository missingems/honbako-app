@testable import Honbako
import Foundation
import HonbakoKit
import Testing

struct HonbakoProblemReportTests {
    private func report(_ family: HonbakoOpenFailure.SourceFamily, _ error: Error?) -> HonbakoProblemReport {
        .init(.opening, family: family, sourceName: "Example", version: "1.4.2, en", error: error, app: "Honbako 1.0.3 (188)")
    }

    @Test("Names the source, the versions and what was thrown")
    func facts() {
        #expect(report(.deviceExtension, SourceError.message("Refresh the chapter list.")).details == """
        Honbako 1.0.3 (188)
        Opening a book: Example 1.4.2, en (on this device)
        Error: Refresh the chapter list.
        """)
        #expect(report(.other, nil).details.hasSuffix("(built in)\nError: none was given"))
        #expect(HonbakoProblemReport.describe(URLError(.badServerResponse)) == "URLError -1011")
    }

    @Test("Says nothing of a Personal Server but its kind")
    func personalServer() {
        for family in [HonbakoOpenFailure.SourceFamily.personalServer, .serverExtension] {
            let report = report(family, SourceError.message("nas.home said no to Example"))
            #expect(!report.body.contains("Example") && !report.body.contains("nas") && !report.body.contains("1.4.2"))
            #expect(report.sourceName == "Personal Server" && report.details.hasSuffix("Error: SourceError"))
        }
    }

    @Test("Leaves out addresses, files and keys", arguments: [
        ("HTTP 500 at https://example.com/book/1?token=abc for you", "HTTP 500 at (address) for you"),
        ("No route to 192.168.1.4:8080", "No route to (address)"),
        ("reader@example.com isn’t signed in", "(email) isn’t signed in"),
        ("open failed: /var/mobile/Containers/Data/x.json", "open failed: (file)"),
        ("Bad key 0123456789abcdef0123456789abcdef", "Bad key (key)"),
        ("two\n  lines", "two lines"),
        ("Unable to resolve host \"example.com\": No address", "Unable to resolve host (address): No address"),
        ("Failed to connect to example.com/93.184.216.34:443", "Failed to connect to (address)"),
        ("nas.home: nodename nor servname provided", "(address): nodename nor servname provided"),
        ("Nothing at /manga/the-title/chapter-3 yet", "Nothing at (path) yet"),
        ("java.io.IOException: and/or java.util.internal.Thing", "java.io.IOException: and/or java.util.internal.Thing"),
    ])
    func cleaned(text: String, expected: String) {
        #expect(HonbakoProblemReport.clean(text) == expected)
    }

    @Test("Stays short") func short() {
        #expect(HonbakoProblemReport.clean(String(repeating: "word ", count: 500)).count == 301)
    }

    @Test("Becomes an email to the developer, whatever the error says")
    func mail() throws {
        let report = report(.deviceExtension, SourceError.message("a&b=c? 50% + ü\u{1F4D6}"))
        let mail = try #require(report.mail)
        let parts = try #require(URLComponents(url: mail, resolvingAgainstBaseURL: false))
        #expect(mail.absoluteString.hasPrefix("mailto:jun@honbako.xyz?"))
        #expect(parts.queryItems?.first { $0.name == "subject" }?.value == "Honbako: Example")
        #expect(parts.queryItems?.first { $0.name == "body" }?.value == report.body)
        #expect(report.body.contains("a&b=c? 50% + ü\u{1F4D6}"))
    }

    @Test("Is offered only for a failure nothing explains")
    @MainActor
    func offered() async {
        let unexplained = await HonbakoOpenFailure.resolve(.failed(.other), sourceKey: "java.0", error: SourceError.message("odd"))
        #expect((unexplained.report != nil) == (unexplained.kind == .generic))
        #expect(await HonbakoOpenFailure.resolve(.noChapters, sourceKey: "java.0").report == nil)
    }

    @Test("A folder is named after any chapter, however long its key")
    func longKeys() {
        let long = String(repeating: "章{\"id\":1}", count: 60)
        #expect(long.asFileName.utf16.count <= 200)
        #expect(long.asFileName == long.asFileName && long.asFileName != (long + "2").asFileName)
        #expect("chapter 1|a#b".asFileName == "chapter 1|a#b")
        let usual = String(repeating: "章", count: 250)
        #expect(usual.asFileName == usual)
    }
}
