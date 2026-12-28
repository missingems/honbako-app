@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite("Landing on the page", .serialized) struct HonbakoLandingSharpnessTests {
    private struct Difference: CustomStringConvertible {
        var mean: Double, over24: Double
        var description: String { String(format: "mean %.2f, %.2f%% of pixels off by more than 24", mean, over24 * 100) }
    }

    @Test("A landed book is the reader's page, to the eye exactly", arguments: [CGSize(width: 951, height: 669), CGSize(width: 440, height: 956)])
    func landsOnThePage(screen: CGSize) async throws {
        for width in [800, 1115, 2000] {
            let (reader, window, store) = try await reader(on: screen, page: CGSize(width: width, height: width * 1435 / 1000))
            defer { window.isHidden = true; window.rootViewController = nil; Task { await store.removeAll() } }
            let page = try #require(glass(of: reader.view))
            let print = try #require(HonbakoBookSpreadCache.render(reader.view))
            #expect(print.cgImage.map { CGSize(width: $0.width, height: $0.height) } == CGSize(width: page.width, height: page.height))
            let stage = HonbakoBookRiffleStageView(frame: CGRect(origin: .zero, size: screen), cover: nil, spread: print,
                paired: reader.pairsPages, rightToLeft: true,
                choreography: .init(readingFraction: 0.3, rightToLeft: true, paired: reader.pairsPages, pageCount: 60))
            window.addSubview(stage)
            #expect(stage.draw(clock: 1, source: CGRect(x: 40, y: 200, width: 100, height: 150)))
            let landed = difference(try #require(glass(of: stage)), page)
            #expect(landed.mean < 1.2 && landed.over24 < 0.002, "\(Int(screen.width)) wide, page \(width): \(landed)")
            stage.removeFromSuperview()
        }
    }

    @Test("The end of a flight is the page, however long the flight was recorded",
          arguments: [CGSize(width: 951, height: 669), CGSize(width: 440, height: 956)], [true, false])
    func recordedFlightEndsOnThePage(screen: CGSize, rightToLeft: Bool) async throws {
        let (reader, window, store) = try await reader(on: screen, page: CGSize(width: 1115, height: 1600))
        defer { window.isHidden = true; window.rootViewController = nil; Task { await store.removeAll() } }
        let page = try #require(glass(of: reader.view))
        let print = try #require(HonbakoBookSpreadCache.render(reader.view))
        let paired = reader.pairsPages
        let source = CGRect(x: 40, y: 200, width: 100, height: 150)
        for (fraction, pages) in [(1.0, 3), (0.5, 12)] {
            let choreography = HonbakoBookOpeningChoreography(readingFraction: fraction, rightToLeft: rightToLeft, paired: paired, pageCount: pages)
            for frame in 0..<6 {
                let stage = HonbakoBookRiffleStageView(frame: CGRect(origin: .zero, size: screen), cover: nil, spread: print, paired: paired,
                                                       rightToLeft: rightToLeft, choreography: choreography)
                window.addSubview(stage)
                let start = choreography.duration * 0.5 + Double(frame) / 60
                #expect(stage.draw(clock: CGFloat(start / choreography.duration), source: source))
                let flight = try #require(stage.rehearse(from: start, to: choreography.duration, source: source))
                stage.play(flight, zero: CACurrentMediaTime() - choreography.duration - 1)
                try await Task.sleep(for: .milliseconds(frame == 0 ? 400 : 50))
                var held = difference(try #require(glass(of: window)), page)
                for _ in 0..<5 where held.mean >= 1.2 || held.over24 >= 0.002 {
                    try await Task.sleep(for: .milliseconds(200))
                    held = difference(try #require(glass(of: window)), page)
                }
                #expect(held.mean < 1.2 && held.over24 < 0.002, "\(Int(screen.width)) wide, \(pages) pages, \(frame) frames later, rtl \(rightToLeft): \(held)")
                stage.removeFromSuperview()
            }
        }
    }

    @Test("The cover never comes through a page lying on it", arguments: [true, false])
    func coverStaysUnderThePages(rightToLeft: Bool) async throws {
        let screen = CGSize(width: 951, height: 669)
        let window = try window(screen)
        defer { window.isHidden = true }
        let source = CGRect(x: 40, y: 200, width: 100, height: 150)
        for (fraction, pages) in [(1.0, 3), (0.5, 12), (0.5, 60), (0.5, 300)] {
            let choreography = HonbakoBookOpeningChoreography(readingFraction: fraction, rightToLeft: rightToLeft, paired: true, pageCount: pages)
            let last = choreography.leafCount - 1
            let landed = try #require(Swift.stride(from: 0, to: choreography.duration, by: 1.0 / 240).first { choreography.leafTurn(last, along: 1, atTime: $0) >= 1 })
            let stage = HonbakoBookRiffleStageView(frame: CGRect(origin: .zero, size: screen), cover: plain(.red, CGSize(width: 200, height: 300)),
                spread: plain(.blue, CGSize(width: 951, height: 669)), paired: true, rightToLeft: rightToLeft, choreography: choreography)
            window.addSubview(stage)
            func paint(_ layer: CALayer) {
                if layer.name == "endpaper" { layer.contents = nil; layer.backgroundColor = UIColor.red.cgColor }
                layer.sublayers?.forEach(paint)
            }
            paint(stage.layer)
            let start = landed - 0.1
            #expect(stage.draw(clock: CGFloat(start / choreography.duration), source: source))
            let flight = try #require(stage.rehearse(from: start, to: choreography.duration, source: source))
            let zero = CACurrentMediaTime()
            stage.play(flight, zero: zero)
            stage.layer.speed = 0
            for step in Swift.stride(from: start, through: choreography.duration + 0.05, by: 1.0 / 240) {
                stage.layer.timeOffset = zero + step
                CATransaction.flush()
                let shown = redInside(try #require(glass(of: window)))
                let unread = rightToLeft ? shown.left : shown.right, read = rightToLeft ? shown.right : shown.left
                #expect(unread < 0.001 && (step < landed || read < 0.001), "\(pages) pages, rtl \(rightToLeft), \(step): \(shown)")
            }
            stage.removeFromSuperview()
        }
    }

    private func plain(_ color: UIColor, _ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { color.setFill(); $0.fill(CGRect(origin: .zero, size: size)) }
    }

    private func redInside(_ image: CGImage) -> (left: Double, right: Double) {
        let width = 238, height = 167
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func pixel(_ x: Int, _ y: Int) -> (red: Bool, blue: Bool) {
            let at = (y * width + x) * 4
            return (bytes[at] > 110 && bytes[at + 2] < 90, bytes[at + 2] > 110 && bytes[at] < 90)
        }
        var minX = width, maxX = 0, minY = height, maxY = 0
        for y in 0..<height { for x in 0..<width where pixel(x, y).blue { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        guard maxX > minX, maxY > minY else { return (1, 1) }
        let middle = width / 2
        minX = min(minX, width - 1 - maxX); maxX = width - 1 - minX
        func share(_ range: Range<Int>) -> Double {
            var red = 0, all = 0
            let inset = (maxY - minY) * 15 / 100
            for y in (minY + inset)..<max(minY + inset + 1, maxY - inset) { for x in range { all += 1; if pixel(x, y).red { red += 1 } } }
            return Double(red) / Double(max(1, all))
        }
        return (share((minX + 3)..<max(minX + 4, middle - 2)), share((middle + 3)..<max(middle + 4, maxX - 2)))
    }

    @Test("Pages that come while the book is in the air are landed on as exactly")
    func latePagesLandExactly() async throws {
        let screen = CGSize(width: 951, height: 669)
        let (reader, window, store) = try await reader(on: screen, page: CGSize(width: 1115, height: 1600))
        defer { window.isHidden = true; window.rootViewController = nil; Task { await store.removeAll() } }
        let page = try #require(glass(of: reader.view))
        let print = try #require(HonbakoBookSpreadCache.render(reader.view))
        let stage = HonbakoBookRiffleStageView(frame: CGRect(origin: .zero, size: screen), cover: nil, spread: nil,
            paired: true, rightToLeft: true, choreography: .init(readingFraction: 0.3, rightToLeft: true, paired: true, pageCount: 60))
        window.addSubview(stage)
        #expect(stage.draw(clock: 1, source: CGRect(x: 40, y: 200, width: 100, height: 150)))
        stage.supply(spread: print, animated: false)
        let landed = difference(try #require(glass(of: stage)), page)
        #expect(landed.mean < 1.2 && landed.over24 < 0.002, "\(landed)")
    }

    @Test("The print kept for the next opening is as sharp as the page")
    func keptPrintIsSharp() async throws {
        let (reader, window, store) = try await reader(on: CGSize(width: 951, height: 669), page: CGSize(width: 1115, height: 1600))
        defer { window.isHidden = true; window.rootViewController = nil; Task { await store.removeAll() } }
        let page = try #require(glass(of: reader.view))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("spreads-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = HonbakoLastSpreadStore(directory: folder)
        kept.keep(try #require(HonbakoBookSpreadCache.render(reader.view)),
                  facts: .init(paired: true, rightToLeft: true, readingFraction: 0.2, viewportWidth: 951, viewportHeight: 669, paper: "ffffff"), for: "k")
        await kept.flush()
        let print = try #require(await kept.print(for: "k")?.cgImage)
        #expect(print.width == page.width && print.height == page.height)
        let apart = difference(print, page)
        #expect(apart.mean < 4 && apart.over24 < 0.01, "\(apart)")
        #expect(HonbakoScreenPrint.surface(of: print) != nil)
    }

    @Test("A sampled image is what the display makes of it, wherever it lies")
    func samplesAsTheDisplay() async throws {
        let image = try #require(tone(CGSize(width: 300, height: 430)).cgImage)
        let window = try window(CGSize(width: 320, height: 480))
        defer { window.isHidden = true }
        for frame in [CGRect(x: 10, y: 10, width: 200, height: 286.7), CGRect(x: 7.3, y: 5.8, width: 131.4, height: 190.2), CGRect(x: -20.5, y: 30.2, width: 301.7, height: 432)] {
            let view = UIImageView(image: UIImage(cgImage: image))
            view.contentMode = .scaleToFill
            view.frame = frame
            window.addSubview(view)
            let shown = try #require(glass(of: window)), scale = CGFloat(shown.width) / 320
            let made = try #require(HonbakoScreenPrint.sampled(image, over: frame.applying(.init(scaleX: scale, y: scale)),
                                                               within: CGRect(x: 0, y: 0, width: shown.width, height: shown.height)))
            let part = try #require(shown.cropping(to: made.frame))
            let apart = difference(made.image, part)
            #expect(apart.mean < 1 && apart.over24 < 0.005, "\(frame): \(apart)")
            view.removeFromSuperview()
        }
    }

    private func tone(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            for y in stride(from: 0, to: Int(size.height), by: 4) {
                for x in stride(from: (y / 4 % 2) * 2, to: Int(size.width) / 2, by: 4) { context.fill(CGRect(x: x, y: y, width: 2, height: 2)) }
            }
            for line in 0..<40 {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: size.width / 2 + CGFloat(line) * 9, y: 0))
                path.addLine(to: CGPoint(x: size.width, y: CGFloat(line) * 40 + 100))
                path.lineWidth = 2
                path.stroke()
            }
            ("DARK FOR YEARS." as NSString).draw(at: CGPoint(x: size.width * 0.55, y: size.height * 0.8),
                                                 withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40)])
        }
    }

    private func window(_ size: CGSize) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.backgroundColor = .white
        window.isHidden = false
        return window
    }

    private func reader(on screen: CGSize, page: CGSize) async throws -> (ReaderPagedViewController, UIWindow, ReaderTemporaryPageStore) {
        let store = ReaderTemporaryPageStore()
        let reader = ReaderPagedViewController(source: nil, manga: .init(sourceKey: "sumi-test", key: "tone", title: "Tone"), temporaryPageStore: store)
        reader.readingMode = .rtl
        let chapter = HonbakoKit.Chapter(key: "tone-\(UUID())")
        reader.chapter = chapter
        let window = try window(screen)
        window.rootViewController = reader
        let image = tone(page)
        reader.pageList.show((0..<6).map { .init(sourceId: "sumi-test", chapterId: chapter.id, index: $0, image: image) }, of: chapter)
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...6)
        reader.honbakoMove(toCanonicalPage: 2)
        for _ in 0..<20 {
            window.layoutIfNeeded()
            reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        return (reader, window, store)
    }

    private func glass(of view: UIView) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = view.traitCollection.displayScale
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }.cgImage
    }

    private func difference(_ one: CGImage, _ other: CGImage) -> Difference {
        let width = min(one.width, other.width), height = min(one.height, other.height)
        func grey(_ image: CGImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height)
            guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return bytes }
            context.interpolationQuality = .none
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return bytes
        }
        let a = grey(one), b = grey(other)
        var total = 0, over = 0
        for index in a.indices {
            let apart = abs(Int(a[index]) - Int(b[index]))
            total += apart
            if apart > 24 { over += 1 }
        }
        return Difference(mean: Double(total) / Double(a.count), over24: Double(over) / Double(a.count))
    }
}
