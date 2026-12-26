#if HONBAKO_APP
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

final class JavaExtensionHost: NSObject, JavaExtensionHosting, @unchecked Sendable {
    static let shared = JavaExtensionHost()

    private let lock = NSLock()
    private var number = 0
    private var pages: [Int: JavaExtensionWebPage] = [:]
    private var scripts: [Int: JavaExtensionScript] = [:]

    private func keep<Item>(_ item: Item, in list: ReferenceWritableKeyPath<JavaExtensionHost, [Int: Item]>) -> Int {
        lock.withLock { number += 1; self[keyPath: list][number] = item; return number }
    }

    struct Refused: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    func answer(_ request: String) -> String? {
        let reply: [String: Any]
        do {
            guard let question = try JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any],
                  let operation = question["op"] as? String else { throw Refused("Invalid question") }
            reply = try answer(operation, question)
        } catch {
            reply = ["error": error.localizedDescription]
        }
        guard JSONSerialization.isValidJSONObject(reply), let data = try? JSONSerialization.data(withJSONObject: reply) else {
            return #"{"error":"The answer can't be given as text"}"#
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func answer(_ operation: String, _ question: [String: Any]) throws -> [String: Any] {
        let id = question["id"] as? Int ?? 0
        switch operation {
            case "page.open":
                return ["id": keep(JavaExtensionWebPage(blockedSites: question["blocked"] as? [String] ?? []), in: \.pages)]
            case "page.close":
                lock.withLock { pages.removeValue(forKey: id) }?.close()
                return [:]
            case "page.next":
                return page(id)?.next() ?? ["event": "closed"]
            case _ where operation.hasPrefix("page."):
                page(id)?.perform(String(operation.dropFirst(5)), question)
                return [:]
            case "script.open":
                return ["id": keep(try JavaExtensionScript(), in: \.scripts)]
            case "script.close":
                lock.withLock { scripts.removeValue(forKey: id) }?.close()
                return [:]
            case _ where operation.hasPrefix("script."):
                guard let script = lock.withLock({ scripts[id] }) else { throw Refused("The script engine is closed") }
                switch operation {
                    case "script.run": return try script.run(question["source"] as? String ?? "")
                    case "script.answer": return try script.answer(question["value"], failure: question["failure"] as? String)
                    case "script.bind":
                        script.bind(question["name"] as? String ?? "", methods: question["methods"] as? [String] ?? [])
                        return [:]
                    default: throw Refused("Unknown question")
                }
            default: throw Refused("Unknown question")
        }
    }

    private func page(_ id: Int) -> JavaExtensionWebPage? { lock.withLock { pages[id] } }

    private static let maximumPixels = 20_000_000

    func pixels(ofPicture picture: Data, sample: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let step = max(1, sample), width = max(1, image.width / step), height = max(1, image.height / step)
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let header = [Int32(width), Int32(height), opaque ? 1 : 0]
        var result = header.withUnsafeBytes { Data($0) }
        guard sample > 0 else { return result }
        guard width * height <= Self.maximumPixels else { return nil }
        result.count += width * height * 4
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        if opaque, let space = image.colorSpace, space.model == .monochrome {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.draw(image, in: area)
            guard let greys = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            result.withUnsafeMutableBytes { bytes in
                let pixels = bytes.bindMemory(to: UInt32.self)
                for index in 0..<(width * height) { pixels[3 + index] = 0xff00_0000 | UInt32(greys[index]) * 0x01_0101 }
            }
            return result
        }
        let drawn = result.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = Self.context(on: bytes.baseAddress! + 12, width: width, height: height, opaque: opaque) else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: area)
            let pixels = bytes.bindMemory(to: UInt32.self)
            for index in 3..<(3 + width * height) {
                let value = pixels[index]
                if opaque { pixels[index] = value | 0xff00_0000; continue }
                let alpha = value >> 24
                guard alpha != 255, alpha != 0 else { continue }
                func full(_ part: UInt32) -> UInt32 { min(255, (part * 255 + alpha / 2) / alpha) }
                pixels[index] = alpha << 24 | full(value >> 16 & 255) << 16 | full(value >> 8 & 255) << 8 | full(value & 255)
            }
            return true
        }
        return drawn ? result : nil
    }

    private static func context(on data: UnsafeMutableRawPointer, width: Int, height: Int, opaque: Bool) -> CGContext? {
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        return CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    func picture(fromPixels pixels: Data, width: Int, height: Int, opaque: Bool, png: Bool, quality: Int) -> Data? {
        guard width > 0, height > 0, width * height <= Self.maximumPixels, pixels.count == width * height * 4,
              let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: (opaque || !png ? CGImageAlphaInfo.noneSkipFirst : .first).rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let file = NSMutableData()
        let type = png ? UTType.png : .jpeg
        guard let destination = CGImageDestinationCreateWithData(file, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, png ? nil
            : [kCGImageDestinationLossyCompressionQuality: Double(min(100, max(0, quality))) / 100] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? file as Data : nil
    }
}
#endif
