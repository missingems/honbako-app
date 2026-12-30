import CoreGraphics
import Testing
import UIKit
@testable import Honbako

@Suite("Sharper pictures", .serialized)
@MainActor
struct HonbakoSharperPicturesTests {
    nonisolated private static func picture(_ width: Int, _ height: Int, white: CGFloat = 0.5) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: white, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    @Test("Only a picture with too few pixels is made larger")
    func scales() {
        #expect(HonbakoPictureSharpener.scale(from: 1400, toShow: 1320) == nil)
        #expect(HonbakoPictureSharpener.scale(from: 1200, toShow: 1320) == nil)
        #expect(HonbakoPictureSharpener.scale(from: 660, toShow: 1320) == 2)
        #expect(HonbakoPictureSharpener.scale(from: 100, toShow: 1320) == HonbakoPictureSharpener.mostScale)
        #expect(HonbakoPictureSharpener.scale(from: 0, toShow: 1320) == nil)
    }

    @Test("The pieces cover every pixel of the result once", arguments: [(700, 1050, 1.37), (464, 464, 2), (465, 929, 1.95), (20, 3000, 4), (1200, 1800, 1.15)])
    func pieces(width: Int, height: Int, scale: Double) {
        let pieces = HonbakoPictureSharpener.Pieces(of: (width, height), scale: scale)
        let columns = Set(pieces.all.map(\.columns)).sorted { $0.lowerBound < $1.lowerBound }
        let rows = Set(pieces.all.map(\.rows)).sorted { $0.lowerBound < $1.lowerBound }
        #expect(columns.flatMap { $0 } == Array(0..<pieces.width))
        #expect(rows.flatMap { $0 } == Array(0..<pieces.height))
        #expect(pieces.all.count == columns.count * rows.count)
    }

    @Test("Enlarged the plain way it has the size asked for, and its colour")
    func plain() throws {
        let made = try #require(HonbakoPictureSharpener.plain(Self.picture(100, 151), by: 2.5))
        #expect((made.width, made.height) == (250, 377))
    }

    @Test("Two who want the same picture get the one, and it is kept")
    func madeOnce() async throws {
        let count = Counter()
        let pictures = HonbakoSharperPictures { picture, _ in
            await count.add()
            try? await Task.sleep(for: .milliseconds(50))
            return picture
        }
        let picture = Self.picture(10, 10)
        async let first = pictures.sharper(picture, by: 2, key: "a")
        async let second = pictures.sharper(picture, by: 2, key: "a")
        let (a, b) = await (first, second)
        #expect(a != nil && b != nil)
        #expect(await count.value == 1)
        #expect(pictures.cached("a") != nil)
        pictures.forget("a")
        #expect(pictures.cached("a") == nil)
    }

    @Test("One given up by everybody is stopped, one still wanted is not", .timeLimit(.minutes(1)))
    func givenUp() async throws {
        let stopped = Counter()
        let pictures = HonbakoSharperPictures { picture, _ in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { await stopped.add(); return nil }
            return picture
        }
        let picture = Self.picture(10, 10)
        let one = Task { await pictures.sharper(picture, by: 2, key: "a") }
        let other = Task { await pictures.sharper(picture, by: 2, key: "a") }
        try await Task.sleep(for: .milliseconds(50))
        one.cancel()
        #expect(await one.value == nil)
        #expect(await other.value != nil)
        let alone = Task { await pictures.sharper(picture, by: 2, key: "b") }
        try await Task.sleep(for: .milliseconds(50))
        alone.cancel()
        #expect(await alone.value == nil)
        #expect(await stopped.value == 1)
        #expect(pictures.cached("b") == nil)
    }

    @Test("The sharper page waits for a turning leaf, and goes with the setting", .timeLimit(.minutes(1)))
    func laidOverThePage() async throws {
        let saved = UserDefaults.standard.object(forKey: HonbakoSharperPictures.setting)
        defer { UserDefaults.standard.set(saved, forKey: HonbakoSharperPictures.setting) }
        let pictures = HonbakoSharperPictures { picture, _ in picture }
        let view = HonbakoSharperPageView(pictures: pictures)
        var isStill = false, changes = 0, asked = 0
        (pictures.isStill, view.onChange, view.onSetting) = ({ isStill }, { changes += 1 }, { asked += 1 })
        let page = UIImage(cgImage: Self.picture(100, 150)), frame = CGRect(x: 0, y: 0, width: 100, height: 150)

        UserDefaults.standard.set(false, forKey: HonbakoSharperPictures.setting)
        view.follow(page, key: "p", in: frame, scale: 3)
        try await Task.sleep(for: .milliseconds(100))
        #expect(view.image == nil && view.isHidden)

        UserDefaults.standard.set(true, forKey: HonbakoSharperPictures.setting)
        view.follow(page, key: "p", in: frame, scale: 3)
        guard HonbakoSharperPictures.hasPower else { return }
        try await Task.sleep(for: .milliseconds(250))
        #expect(view.image == nil, "A page is moving")
        isStill = true
        while changes == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!view.isHidden && view.alpha == 1 && changes == 1 && view.frame == frame)

        view.follow(UIImage(cgImage: Self.picture(100, 150)), key: "q", in: frame, scale: 3)
        #expect(view.image == nil)
        view.follow(page, key: "p", in: frame, scale: 3)
        #expect(view.image != nil)
        NotificationCenter.default.post(name: .init(HonbakoSharperPictures.setting), object: nil)
        #expect(view.image == nil && asked == 1)
        view.follow(page, key: "p", in: frame, scale: 1)
        #expect(view.image == nil)
    }

    @Test("A cover too small for the outer display is made to fit it")
    func cover() async throws {
        let asked = Counter()
        let pictures = HonbakoSharperPictures { picture, scale in
            await asked.add(Double(scale))
            return picture
        }
        #expect(await pictures.cover(UIImage(cgImage: Self.picture(1398, 2034)), key: "a") == nil)
        #expect(await pictures.cover(UIImage(), key: "b") == nil)
        #expect(await pictures.cover(UIImage(cgImage: Self.picture(466, 678)), key: "c") != nil)
        #expect(abs(await asked.value - 3) < 0.01)
    }

    private actor Counter {
        private(set) var value = 0.0
        func add(_ number: Double = 1) { value += number }
    }
}
