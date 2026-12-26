import CoreGraphics
import Foundation
@testable import Honbako
import HonbakoKit
import Testing
import WebKit
import UIKit

@Suite(.serialized) struct HonbakoJavaExtensionHostTests {
    private func ask(_ question: [String: Any]) throws -> [String: Any] {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: question), as: UTF8.self)
        let answer = try #require(JavaExtensionHost.shared.answer(text))
        return try #require(try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
    }

    @Test("A script gives its value, keeps its state and reports what it throws")
    func scripts() throws {
        let id = try #require(try ask(["op": "open"])["id"] as? Int)
        _ = try ask(["op": "run", "id": id, "source": "var a = 20; function twice(n) { return n * 2 }"])
        let value = try ask(["op": "run", "id": id, "source": "twice(a) + 2"])["value"] as? [String: String]
        #expect(value?["n"] == "42.0")
        #expect(try ask(["op": "run", "id": id, "source": "'a' + 'b'"])["value"] as? String == "ab")
        #expect((try ask(["op": "run", "id": id, "source": "nothing.here"])["error"] as? String)?.contains("nothing") == true)
        _ = try ask(["op": "close", "id": id])
        #expect(try ask(["op": "run", "id": id, "source": "1"])["error"] != nil)
    }

    @Test("A script has no page, network, files or timers", arguments: ["window", "document", "fetch", "XMLHttpRequest", "WebSocket", "localStorage", "require", "process", "setTimeout"])
    func scriptAlone(name: String) throws {
        let id = try #require(try ask(["op": "open"])["id"] as? Int)
        #expect(try ask(["op": "run", "id": id, "source": "typeof \(name)"])["value"] as? String == "undefined")
        _ = try ask(["op": "close", "id": id])
    }

    @Test("A script waits for what the extension answers")
    func scriptCalls() throws {
        let id = try #require(try ask(["op": "open"])["id"] as? Int)
        _ = try ask(["op": "bind", "id": id, "name": "app", "methods": ["name"]])
        let call = try ask(["op": "run", "id": id, "source": "app.name('x') + '!'"])["call"] as? [String: Any]
        #expect(call?["method"] as? String == "name")
        #expect(try ask(["op": "answer", "id": id, "value": "Honbako"])["value"] as? String == "Honbako!")
        _ = try ask(["op": "close", "id": id])
    }

    @Test("An extension that needs a browser says so, and so does the app")
    func noBrowser() {
        for words in ["This extension needs a web browser", "java.lang.IllegalStateException: This extension needs a web browser"] {
            let failure = JavaExtensionRuntime.failure(errorType: "java.lang.IllegalStateException", error: words)
            #expect(failure == .message(JavaExtensionRuntime.needsBrowserMessage))
            #expect(HonbakoOpenFailure.signal(for: failure) == .needsBrowser)
        }
    }

    #if HONBAKO_JAVA_WEB
    @Test("Hidden pages stay off this device, the local network and refused sites", arguments: [
        ("https://localhost/", true), ("http://127.0.0.1:8080/", true), ("http://192.168.1.1/", true), ("http://10.0.0.2/", true),
        ("http://172.20.0.1/", true), ("http://[::1]/", true), ("https://printer.local/", true), ("http://nas/", true), ("http://router:8080/", true),
        ("file:///etc/hosts", true), ("tel:123", true), ("itms-apps://apps.apple.com/", true), ("https://refused.example/", true),
        ("https://www.refused.example/a", true), ("https://site.example/", false), ("https://notrefused.example/", false)
    ])
    func whereAPageMayGo(address: String, refused: Bool) throws {
        #expect(JavaExtensionWebPage.refuses(try #require(URL(string: address)), blockedSites: ["refused.example"]) == refused)
    }

    @Test("A site's check for people is known by its header", arguments: [
        ("cf-mitigated", "challenge", true), ("X-Amzn-Waf-Action", "captcha", true), ("x-amzn-waf-action", "challenge", true),
        ("x-amzn-waf-action", "block", false), ("Server", "cloudflare", false)
    ])
    func checks(header: String, value: String, isCheck: Bool) throws {
        let url = try #require(URL(string: "https://site.example/"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: [header: value]))
        #expect(JavaExtensionWebPage.isCheck(response) == isCheck)
    }

    private func page(_ html: String, then script: String, until wanted: Set<String> = []) async throws -> (events: [[String: Any]], value: String?) {
        struct Said: @unchecked Sendable { var events: [[String: Any]] = []; var value: String? }
        let id = try #require(try ask(["op": "page.open", "blocked": ["refused.example"]])["id"] as? Int)
        _ = try ask(["op": "page.html", "id": id, "url": "https://site.example/", "html": html])
        let said = try await Task.detached { [self] in
            var said = Said(), missing = wanted
            for _ in 0..<60 {
                let event = try ask(["op": "page.next", "id": id]), kind = event["event"] as? String ?? ""
                said.events.append(event)
                missing.remove(kind)
                if kind == "finished" { _ = try ask(["op": "page.run", "id": id, "source": script, "number": 7]) }
                if kind == "result" { said.value = event["value"] as? String }
                if kind == "none" || (said.value != nil && missing.isEmpty) { break }
            }
            return said
        }.value
        _ = try ask(["op": "page.close", "id": id])
        #expect(try ask(["op": "page.next", "id": id])["event"] as? String == "closed")
        return (said.events, said.value)
    }

    @Test("A hidden page runs its site's script and can't look around the local network")
    func pageRuns() async throws {
        let said = try await page("<title>Site</title><script>window.sum = 40 + 2</script>",
                                  then: "[sum, typeof RTCPeerConnection, typeof webkitRTCPeerConnection, location.href]")
        #expect(said.value == #"[42,"undefined","undefined","https:\/\/site.example\/"]"#)
        #expect(said.events.contains { $0["title"] as? String == "Site" })
    }

    @Test("A check for people doesn't run in a hidden page, which says that it met one", arguments: [
        "https://challenges.cloudflare.com/turnstile/v0/api.js", "https://js.hcaptcha.com/1/api.js", "https://www.google.com/recaptcha/api.js",
        "https://site.example/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1"
    ])
    func pageMeetsCheck(script: String) async throws {
        let said = try await page("<script src=\"\(script)\"></script>", then: "typeof turnstile + typeof hcaptcha + typeof grecaptcha", until: ["check"])
        #expect(said.value == #""undefinedundefinedundefined""#)
        #expect(said.events.contains { $0["event"] as? String == "check" })
    }

    @Test("What an extension asks right after its page waits for that page")
    func pageComesFirst() async throws {
        let id = try #require(try ask(["op": "page.open", "blocked": []])["id"] as? Int)
        _ = try ask(["op": "page.html", "id": id, "url": "https://site.example/", "html": "<p>1</p>", "wait": true])
        _ = try ask(["op": "page.run", "id": id, "source": "['a', 'b'].map(k => localStorage.getItem(k)).concat(location.host)", "number": 7])
        let value = try await Task.detached { [self] () -> String? in
            for _ in 0..<20 {
                let event = try ask(["op": "page.next", "id": id])
                if event["event"] as? String == "result" { return event["value"] as? String }
            }
            return nil
        }.value
        _ = try ask(["op": "page.close", "id": id])
        #expect(value == #"[null,null,"site.example"]"#)
    }

    @Test("A hidden page keeps nothing for the next one")
    func pageForgets() async throws {
        #expect(try await page("", then: "localStorage.setItem('a', '1'); localStorage.getItem('a')").value == #""1""#)
        #expect(try await page("", then: "localStorage.getItem('a')").value == "null")
    }
    #else
    @Test("A build without web pages refuses one in words the app knows")
    func noPage() throws {
        #expect(try ask(["op": "page.open"])["error"] as? String == "This extension needs a web browser")
    }
    #endif

    @Test("A picture's pixels come back as they were")
    func pictures() throws {
        let pixels: [UInt32] = [0xffff_0000, 0xff00_ff00, 0xff00_00ff, 0x8040_2010]
        let host = JavaExtensionHost.shared
        let file = try #require(host.picture(fromPixels: pixels.withUnsafeBytes { Data($0) }, width: 2, height: 2, opaque: false, png: true, quality: 100))
        let read = try #require(host.pixels(ofPicture: file, sample: 1)).withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        #expect(read[0] == 2 && read[1] == 2 && read[2] == 0)
        #expect(Array(read[3...5]) == Array(pixels[0...2]))
        #expect(read[6] >> 24 == 0x80)
        #expect(host.pixels(ofPicture: Data("not a picture".utf8), sample: 1) == nil)
    }

    @Test("Only a picture with a note goes through its extension, until it proves needless")
    func habits() {
        #expect(JavaExtensionPicture.note(on: "https://a.example/1.jpg") == nil)
        #expect(JavaExtensionPicture.note(on: "https://a.example/1.jpg#") == nil)
        #expect(JavaExtensionPicture.note(on: "https://a.example/1.jpg#key=1") == "key=1")
        var habits = JavaExtensionPictureHabits()
        func page(_ number: Int, _ kind: String = "page") -> String { "https://a.example/\(number).jpg#\(kind)=\(number + 100000)" }
        for number in 0..<JavaExtensionPictureHabits.enough {
            #expect(habits.goesThroughExtension(page(number)))
            habits.note(page(number), asSent: true)
        }
        #expect(!habits.goesThroughExtension(page(99)))
        #expect(habits.goesThroughExtension(page(1, "key")))
        habits.note(page(1, "key"), asSent: false)
        for number in 0..<20 { habits.note(page(number, "key"), asSent: true) }
        #expect(habits.goesThroughExtension(page(99, "key")))
        #expect(JavaExtensionPictureHabits.kind(of: "https://a.example/1#mixed=true") != JavaExtensionPictureHabits.kind(of: "https://a.example/1#mixed=false"))
    }

    @Test("A request keeps its picture through a session, which gets what the extension made")
    func session() async throws {
        let made = Data([0xff, 0xd8, 1, 2, 3])
        JavaExtensionRuntime.pictureStandIn = { request in
            #expect(request.page?.imageUrl == "https://a.example/1.jpg#key=7")
            return .init(data: made, mediaType: "image/jpeg; honbako-as-sent")
        }
        defer { JavaExtensionRuntime.pictureStandIn = nil }
        let runner = JavaExtensionRunner(packageName: "test.pictures", source: .init(
            id: "1", name: "Test", language: "en", supportsLatest: false, baseUrl: "https://a.example", headers: nil))
        let address = "https://a.example/1.jpg#key=7"
        let request = try await runner.pictureRequest(url: address, context: ["java.page": "", "java.index": "0", "java.image": address])
        #expect(JavaExtensionPicture.of(request) != nil)
        let configuration = URLSessionConfiguration.ephemeral
        JavaExtensionPictureProtocol.register(in: configuration)
        for session in [URLSession(configuration: configuration), .shared] {
            let (data, response) = try await session.data(for: request)
            #expect(data == made)
            #expect(response.mimeType == "image/jpeg")
        }
    }

    private final class Site: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var asked: [String] = []
        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.host()?.hasSuffix(".pictures.example") == true && JavaExtensionPicture.of(request) == nil
        }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let path = request.url?.lastPathComponent ?? ""
            Self.asked.append(path)
            let status = path.hasPrefix("refused") ? 403 : path.hasPrefix("busy") ? 429 : 200
            let data = path.hasPrefix("picture") ? HonbakoJavaExtensionHostTests.dots(2) : path.hasPrefix("dot") ? HonbakoJavaExtensionHostTests.dots(1) : Data([0x34, 0xbe, 8, 0])
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    static func dots(_ side: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: .init(width: side, height: side), format: format).pngData { UIColor.red.setFill(); $0.fill(.init(x: 0, y: 0, width: side, height: side)) }
    }

    @Test("A picture the site keeps from the app comes through the extension, and the rest of that site's with it")
    func siteFirst() async throws {
        URLProtocol.registerClass(JavaExtensionPictureProtocol.self)
        let sites = URLSessionConfiguration.ephemeral
        sites.protocolClasses = [Site.self]
        JavaExtensionPicture.sessionStandIn = URLSession(configuration: sites)
        defer { JavaExtensionPicture.sessionStandIn = nil }
        let made = Self.dots(4)
        nonisolated(unsafe) var throughExtension: [String] = []
        JavaExtensionRuntime.pictureStandIn = { request in
            let address = try #require(request.page?.imageUrl)
            throughExtension.append(try #require(URL(string: address)).lastPathComponent)
            guard !address.contains("gone") else { throw URLError(.fileDoesNotExist) }
            return .init(data: made, mediaType: "application/octet-stream")
        }
        defer { JavaExtensionRuntime.pictureStandIn = nil }
        let runner = JavaExtensionRunner(packageName: "test.routes", source: .init(
            id: "2", name: "Test", language: "en", supportsLatest: false, baseUrl: "https://a.pictures.example", headers: nil))
        func load(_ host: String, _ name: String) async throws -> (Data, Int?) {
            let address = "https://\(host).pictures.example/\(name)"
            let request = try await JavaExtensionRuntime.$standIn.withValue({ _ in
                #"{"ok":true,"result":{"url":"\#(address)","headers":{"Referer":"https://a.pictures.example/"}}}"#
            }) { try await runner.pictureRequest(url: address, context: ["java.page": "", "java.index": "0", "java.image": address]) }
            #expect(request.value(forHTTPHeaderField: "Referer") == "https://a.pictures.example/")
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode)
        }
        #expect(try await load("locked", "locked1").0 == made)
        #expect(try await load("locked", "locked2").0 == made)
        #expect(try await load("locked", "locked3").0 == made)
        #expect(Site.asked == ["locked1", "locked2"] && throughExtension == ["locked1", "locked2", "locked3"])
        #expect(try await load("refusing", "refused1").0 == made)
        #expect(try await load("dotted", "dot1").0 == made)
        throughExtension = []
        #expect(try await load("missing", "refused-gone").1 == 403)
        #expect(try await load("busy", "busy1").1 == 429)
        #expect(throughExtension == ["refused-gone"])
        for number in 0..<(JavaExtensionPictureRoutes.hopeless + 3) { _ = try? await load("missing", "refused-gone\(number)") }
        #expect(throughExtension.count == JavaExtensionPictureRoutes.hopeless)
        throughExtension = []
        for number in 0..<JavaExtensionPictureRoutes.enough { #expect(try await load("open", "picture\(number)").0 == Self.dots(2)) }
        let address = "https://open.pictures.example/picture9"
        let plain = try await runner.pictureRequest(url: address, context: ["java.page": "", "java.index": "9", "java.image": address])
        #expect(JavaExtensionPicture.of(plain) == nil && throughExtension.isEmpty)
    }

    @Test("A site's check is found in what the extension says went wrong")
    func challenge() {
        func site(_ words: String) -> String? {
            JavaExtensionRuntime.challengedSite(in: NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: words]))?.absoluteString
        }
        #expect(site("Loading the image: java.io.IOException: HonbakoCloudflareChallenge:https://i.example/a/1.jpg") == "https://i.example/a/1.jpg")
        #expect(site("Loading the image: HTTP error 403") == nil)
    }

    @Test("The pass Cloudflare gives a browser reaches the extension")
    func cloudflarePass() throws {
        let site = try #require(URL(string: "https://passed.example/comics")), shared = HTTPCookieStorage.shared
        let given = try #require(HTTPCookie.cookies(withResponseHeaderFields: [
            "Set-Cookie": "cf_clearance=good; Path=/; Domain=.passed.example; Max-Age=3000; HttpOnly; Secure; SameSite=None"
        ], for: site).first)
        var properties = try #require(given.properties)
        properties[HTTPCookiePropertyKey("StoragePartition")] = "https://passed.example"
        let kept = try #require(HTTPCookie(properties: properties))
        #expect(kept.properties?[HTTPCookiePropertyKey("StoragePartition")] != nil)
        let pass = HonbakoCloudflareCheck.outsideBrowser(kept)
        defer { for cookie in [kept, pass] { shared.deleteCookie(cookie) } }
        shared.setCookie(kept)
        #expect(shared.cookies(for: site)?.contains { $0.name == "cf_clearance" } != true)
        shared.setCookie(pass)
        let sent = try #require(shared.cookies(for: site)?.first { $0.name == "cf_clearance" })
        #expect(sent.value == "good" && sent.isHTTPOnly && sent.isSecure && sent.domain == ".passed.example")
        #expect(HonbakoCloudflareCheck.outsideBrowser(given) == given)
        shared.deleteCookie(pass)
        #expect(shared.cookies(for: site)?.contains { $0.name == "cf_clearance" } != true)
    }

    @Test("A host neither way could reach is asked again after a minute")
    func hopelessHostLapses() {
        var routes = JavaExtensionPictureRoutes()
        for _ in 0..<JavaExtensionPictureRoutes.hopeless { routes.note("pictures.example", .nowhere) }
        #expect(routes["pictures.example"] == .site)
        #expect(routes["pictures.example", .now + JavaExtensionPictureRoutes.pause + 1] == .unproven)
    }
}
