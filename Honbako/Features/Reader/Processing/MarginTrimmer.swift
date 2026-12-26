import ImageIO
import Nuke
import UIKit

struct MarginTrimmer: ImageProcessing, Hashable {
    var identifier: String { "com.honbako.crop-borders" }

    func process(_ image: PlatformImage) -> PlatformImage? {
        guard let page = image.cgImage, let proof = Proof(of: page) else { return image }
        let printed = proof.printed ?? CGRect(x: 0, y: 0, width: page.width, height: page.height)
        return page.cropping(to: printed).map { UIImage(cgImage: $0) } ?? image
    }
}

extension MarginTrimmer {
    struct Proof {
        private let bytes: [UInt8]
        private let columns: Int, rows: Int
        private let scale: CGFloat

        init?(of page: CGImage) {
            let longest = CGFloat(max(page.width, page.height))
            guard let coarse = UIImage(cgImage: page).jpegData(compressionQuality: 0),
                  let source = CGImageSourceCreateWithData(coarse as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: max(1, (longest * 0.4).rounded())
                  ] as CFDictionary) else { return nil }
            self.init(small, scale: CGFloat(max(small.width, small.height)) / longest)
        }

        init?(_ picture: CGImage, scale: CGFloat = 1) {
            let (columns, rows) = (picture.width, picture.height)
            var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
            let isDrawn = bytes.withUnsafeMutableBytes { room in
                guard let canvas = CGContext(data: room.baseAddress, width: columns, height: rows, bitsPerComponent: 8,
                                             bytesPerRow: columns * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return false }
                canvas.draw(picture, in: CGRect(x: 0, y: 0, width: columns, height: rows))
                return true
            }
            guard isDrawn else { return nil }
            (self.bytes, self.columns, self.rows, self.scale) = (bytes, columns, rows, scale)
        }

        var printed: CGRect? {
            guard let top = (0..<rows).first(where: { row in (0..<columns).contains { isPrinted($0, row) } }),
                  let bottom = (top..<rows).last(where: { row in (0..<columns).contains { isPrinted($0, row) } }),
                  let left = (0..<columns).first(where: { column in (top...bottom).contains { isPrinted(column, $0) } }),
                  let right = (left..<columns).last(where: { column in (top...bottom).contains { isPrinted(column, $0) } })
            else { return nil }
            return CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale,
                          width: CGFloat(right - left + 1) / scale, height: CGFloat(bottom - top + 1) / scale)
        }

        private func isPrinted(_ column: Int, _ row: Int) -> Bool {
            let at = 4 * (row * columns + column)
            let (clear, colours) = (bytes[at] == 0, bytes[(at + 1)...(at + 3)])
            return !clear && !colours.allSatisfy { $0 > 0xAA } && !colours.allSatisfy { $0 < 0x05 }
        }
    }
}
