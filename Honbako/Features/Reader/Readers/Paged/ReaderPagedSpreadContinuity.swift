import CoreGraphics
import HonbakoKit

enum ReaderPagedSpreadContinuity {
    struct Edges: Equatable, Sendable {
        let left: [UInt8]
        let right: [UInt8]
    }

    static let sampleCount = 96
    private static let sampleWidth = 48
    private static let stripColumns = 1...3

    private static let paperWhite: Double = 232
    private static let solidBlack: Double = 28
    private static let minimumInformativeShare = 0.55
    private static let minimumContrast: Double = 22
    private static let minimumCorrelation = 0.45
    private static let maximumMeanDifference: Double = 40

    static func edges(of image: CGImage) -> Edges? {
        let width = sampleWidth, height = sampleCount
        guard image.width >= width, image.height >= height else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        func strip(_ columns: ClosedRange<Int>) -> [UInt8] {
            (0..<height).map { row in
                let total = columns.reduce(0) { $0 + Int(pixels[row * width + $1]) }
                return UInt8(total / columns.count)
            }
        }
        let mirrored = (width - 1 - stripColumns.upperBound)...(width - 1 - stripColumns.lowerBound)
        return Edges(left: strip(stripColumns), right: strip(mirrored))
    }

    static func continues(_ first: [UInt8], _ second: [UInt8]) -> Bool {
        guard first.count == second.count, !first.isEmpty else { return false }
        let rows = first.indices.filter { row in
            let a = Double(first[row]), b = Double(second[row])
            return (a < paperWhite || b < paperWhite) && (a > solidBlack || b > solidBlack)
        }
        guard Double(rows.count) >= Double(first.count) * minimumInformativeShare else { return false }
        let a = rows.map { Double(first[$0]) }, b = rows.map { Double(second[$0]) }
        let count = Double(rows.count)
        let meanA = a.reduce(0, +) / count, meanB = b.reduce(0, +) / count
        var varianceA = 0.0, varianceB = 0.0, covariance = 0.0, difference = 0.0
        for index in a.indices {
            let da = a[index] - meanA, db = b[index] - meanB
            varianceA += da * da
            varianceB += db * db
            covariance += da * db
            difference += abs(a[index] - b[index])
        }
        guard (varianceA / count).squareRoot() >= minimumContrast,
              (varianceB / count).squareRoot() >= minimumContrast else { return false }
        guard difference / count <= maximumMeanDifference else { return false }
        return covariance / (varianceA * varianceB).squareRoot() >= minimumCorrelation
    }

    static func formsSpread(earlier: Edges, later: Edges, readingMode: ReadingMode) -> Bool {
        readingMode == .rtl ? continues(earlier.left, later.right) : continues(earlier.right, later.left)
    }
}

@MainActor
enum ReaderPagedSpreadStore {
    struct Measured {
        let edges: ReaderPagedSpreadContinuity.Edges
        let source: String?
    }

    private static var chapters: [String: [Int: Measured]] = [:]
    private static var order: [String] = []
    static let chapterLimit = 32

    static func edges(canonicalPage page: Int, source: String?, key: String) -> ReaderPagedSpreadContinuity.Edges? {
        guard let measured = chapters[key]?[page], measured.source == source else { return nil }
        return measured.edges
    }

    static func record(_ edges: ReaderPagedSpreadContinuity.Edges, canonicalPage page: Int, source: String?, key: String) {
        chapters[key, default: [:]][page] = Measured(edges: edges, source: source)
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > chapterLimit { chapters[order.removeFirst()] = nil }
    }

    static func clear(key: String) {
        chapters[key] = nil
        order.removeAll { $0 == key }
    }
}
