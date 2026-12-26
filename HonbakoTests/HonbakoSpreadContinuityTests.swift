@testable import Honbako
import Testing
import UIKit

@MainActor
struct HonbakoSpreadContinuityTests {
    @Test("The two halves of one picture meet at their inner edges, in either reading order")
    func halvesOfOnePicture() throws {
        let halves = try HonbakoSpreadFixture.halves(of: HonbakoSpreadFixture.picture(seed: 7))
        let left = try #require(ReaderPagedSpreadContinuity.edges(of: halves.left))
        let right = try #require(ReaderPagedSpreadContinuity.edges(of: halves.right))
        #expect(ReaderPagedSpreadContinuity.formsSpread(earlier: right, later: left, readingMode: .rtl))
        #expect(ReaderPagedSpreadContinuity.formsSpread(earlier: left, later: right, readingMode: .ltr))
        #expect(!ReaderPagedSpreadContinuity.formsSpread(earlier: left, later: right, readingMode: .rtl),
                "The outer edges of a spread do not meet")
    }

    @Test("Unrelated pages, pages with margins and flat edges are not taken for a spread")
    func ordinaryPages() throws {
        func edges(_ image: UIImage) throws -> ReaderPagedSpreadContinuity.Edges {
            let bitmap = try #require(image.cgImage)
            return try #require(ReaderPagedSpreadContinuity.edges(of: bitmap))
        }
        let one = try HonbakoSpreadFixture.halves(of: HonbakoSpreadFixture.picture(seed: 7))
        let other = try HonbakoSpreadFixture.halves(of: HonbakoSpreadFixture.picture(seed: 99))
        let unrelatedRight = try #require(ReaderPagedSpreadContinuity.edges(of: one.right))
        let unrelatedLeft = try #require(ReaderPagedSpreadContinuity.edges(of: other.left))
        #expect(!ReaderPagedSpreadContinuity.formsSpread(earlier: unrelatedRight, later: unrelatedLeft, readingMode: .rtl))

        let margins = try edges(HonbakoSpreadFixture.page { context, size in
            UIColor.black.setFill()
            context.fill(CGRect(x: 40, y: 60, width: size.width - 80, height: size.height - 120))
        })
        #expect(!ReaderPagedSpreadContinuity.formsSpread(earlier: margins, later: margins, readingMode: .rtl))

        let black = try edges(HonbakoSpreadFixture.page { context, size in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        })
        #expect(!ReaderPagedSpreadContinuity.formsSpread(earlier: black, later: black, readingMode: .rtl))

        let tone = try edges(HonbakoSpreadFixture.page { context, size in
            UIColor(white: 0.55, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 80, width: size.width, height: size.height - 160))
        })
        #expect(!ReaderPagedSpreadContinuity.formsSpread(earlier: tone, later: tone, readingMode: .rtl))
    }

    @Test("Measured edges are kept per chapter and dropped when the page's source changes")
    func store() throws {
        let halves = try HonbakoSpreadFixture.halves(of: HonbakoSpreadFixture.picture(seed: 3))
        let edges = try #require(ReaderPagedSpreadContinuity.edges(of: halves.left))
        let key = "spread-store-\(UUID())"
        defer { ReaderPagedSpreadStore.clear(key: key) }
        ReaderPagedSpreadStore.record(edges, canonicalPage: 4, source: "a.jpg", key: key)
        #expect(ReaderPagedSpreadStore.edges(canonicalPage: 4, source: "a.jpg", key: key) == edges)
        #expect(ReaderPagedSpreadStore.edges(canonicalPage: 4, source: "b.jpg", key: key) == nil)
        #expect(ReaderPagedSpreadStore.edges(canonicalPage: 5, source: "a.jpg", key: key) == nil)
        ReaderPagedSpreadStore.clear(key: key)
        #expect(ReaderPagedSpreadStore.edges(canonicalPage: 4, source: "a.jpg", key: key) == nil)
    }
}

@MainActor
enum HonbakoSpreadFixture {
    static let pageSize = CGSize(width: 400, height: 600)

    static func page(_ draw: (CGContext, CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: pageSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pageSize))
            draw(context.cgContext, pageSize)
        }
    }

    static func picture(seed: UInt64) -> UIImage {
        let size = CGSize(width: pageSize.width * 2, height: pageSize.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) % 1000) / 1000
        }
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var y: CGFloat = -80
            while y < size.height + 80 {
                let height = 18 + next() * 46
                let slant = (next() - 0.5) * 120
                UIColor(white: next() * 0.85, alpha: 1).setFill()
                let band = UIBezierPath()
                band.move(to: CGPoint(x: 0, y: y - slant))
                band.addLine(to: CGPoint(x: size.width, y: y + slant))
                band.addLine(to: CGPoint(x: size.width, y: y + slant + height))
                band.addLine(to: CGPoint(x: 0, y: y - slant + height))
                band.close()
                band.fill()
                y += height
            }
        }
    }

    static func halves(of picture: UIImage) throws -> (left: CGImage, right: CGImage) {
        let image = try #require(picture.cgImage)
        let half = image.width / 2
        let left = try #require(image.cropping(to: CGRect(x: 0, y: 0, width: half, height: image.height)))
        let right = try #require(image.cropping(to: CGRect(x: half, y: 0, width: half, height: image.height)))
        return (left, right)
    }
}
