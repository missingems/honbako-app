import CoreGraphics
import Foundation
@testable import Honbako
import Testing

@Suite(.serialized) struct HonbakoJavaExtensionHostTests {
    private func ask(_ question: [String: Any]) throws -> [String: Any] {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: question), as: UTF8.self)
        let answer = try #require(JavaExtensionHost.shared.answer(text))
        return try #require(try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
    }

    @Test("A script gives its value, keeps its state and reports what it throws")
    func scripts() throws {
        let id = try #require(try ask(["op": "script.open"])["id"] as? Int)
        _ = try ask(["op": "script.run", "id": id, "source": "var a = 20; function twice(n) { return n * 2 }"])
        let value = try ask(["op": "script.run", "id": id, "source": "twice(a) + 2"])["value"] as? [String: String]
        #expect(value?["n"] == "42.0")
        #expect(try ask(["op": "script.run", "id": id, "source": "'a' + 'b'"])["value"] as? String == "ab")
        #expect((try ask(["op": "script.run", "id": id, "source": "nothing.here"])["error"] as? String)?.contains("nothing") == true)
        #expect(try ask(["op": "script.run", "id": id, "source": "typeof window + typeof fetch"])["value"] as? String == "undefinedundefined")
        _ = try ask(["op": "script.close", "id": id])
        #expect(try ask(["op": "script.run", "id": id, "source": "1"])["error"] != nil)
    }

    @Test("A script waits for what the extension answers")
    func scriptCalls() throws {
        let id = try #require(try ask(["op": "script.open"])["id"] as? Int)
        _ = try ask(["op": "script.bind", "id": id, "name": "app", "methods": ["name"]])
        let call = try ask(["op": "script.run", "id": id, "source": "app.name('x') + '!'"])["call"] as? [String: Any]
        #expect(call?["method"] as? String == "name")
        #expect(try ask(["op": "script.answer", "id": id, "value": "Honbako"])["value"] as? String == "Honbako!")
        _ = try ask(["op": "script.close", "id": id])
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

    @Test("Hidden pages stay off this device, the local network and refused sites", arguments: [
        ("https://localhost/", true), ("http://127.0.0.1:8080/", true), ("http://192.168.1.1/", true), ("http://10.0.0.2/", true),
        ("http://172.20.0.1/", true), ("http://[::1]/", true), ("https://printer.local/", true), ("http://nas/", true), ("http://router:8080/", true), ("file:///etc/hosts", true),
        ("https://refused.example/", true), ("https://www.refused.example/a", true), ("https://site.example/", false), ("https://notrefused.example/", false)
    ])
    func whereAPageMayGo(address: String, refused: Bool) throws {
        #expect(JavaExtensionWebPage.refuses(try #require(URL(string: address)), blockedSites: ["refused.example"]) == refused)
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
}
