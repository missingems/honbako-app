import CoreGraphics
import Foundation
@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@Suite(.serialized) struct HonbakoJavaExtensionHostTests {
    @Test("An extension that needs a browser says so, and so does the app")
    func noBrowser() {
        for words in ["This extension needs a web browser", "java.lang.IllegalStateException: This extension needs a web browser"] {
            let failure = JavaExtensionRuntime.failure(errorType: "java.lang.IllegalStateException", error: words)
            #expect(failure == .message(JavaExtensionRuntime.needsBrowserMessage))
            #expect(HonbakoOpenFailure.signal(for: failure) == .needsBrowser)
        }
    }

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

    @Test("A host neither way could reach is asked again after a minute")
    func hopelessHostLapses() {
        var routes = JavaExtensionPictureRoutes()
        for _ in 0..<JavaExtensionPictureRoutes.hopeless { routes.note("pictures.example", .nowhere) }
        #expect(routes["pictures.example"] == .site)
        #expect(routes["pictures.example", .now + JavaExtensionPictureRoutes.pause + 1] == .unproven)
    }
}
