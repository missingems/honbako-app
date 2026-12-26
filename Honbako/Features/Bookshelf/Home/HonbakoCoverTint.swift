import CoreGraphics
import UIKit

struct HonbakoCoverTint: Hashable, Codable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    struct Wash: Hashable, Sendable {
        let red: Double
        let green: Double
        let blue: Double
        let opacity: Double
    }

    static let minimumContrast = 12.0
    static let fadeDuration = 0.8

    static func dominant(in image: CGImage, side: Int = 12) -> HonbakoCoverTint? {
        let side = max(1, side)
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? dominant(rgba: bytes) : nil
    }

    static func dominant(rgba: [UInt8]) -> HonbakoCoverTint? {
        let groups = 12
        var sums = [(red: Double, green: Double, blue: Double, weight: Double)](
            repeating: (0, 0, 0, 0), count: groups)
        var plain = (red: 0.0, green: 0.0, blue: 0.0, count: 0.0)
        for index in stride(from: 0, to: rgba.count - 3, by: 4) {
            let alpha = Double(rgba[index + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = min(1, Double(rgba[index]) / 255 / alpha), g = min(1, Double(rgba[index + 1]) / 255 / alpha)
            let b = min(1, Double(rgba[index + 2]) / 255 / alpha)
            plain.red += r; plain.green += g; plain.blue += b; plain.count += 1
            let (hue, saturation, brightness) = hsb(red: r, green: g, blue: b)
            let weight = saturation * brightness
            guard weight > 0.08 else { continue }
            let group = min(groups - 1, Int(hue * Double(groups)))
            sums[group].red += r * weight; sums[group].green += g * weight
            sums[group].blue += b * weight; sums[group].weight += weight
        }
        guard plain.count > 0 else { return nil }
        guard let best = sums.max(by: { $0.weight < $1.weight }), best.weight > plain.count * 0.01 else {
            return HonbakoCoverTint(red: plain.red / plain.count, green: plain.green / plain.count,
                                    blue: plain.blue / plain.count)
        }
        return HonbakoCoverTint(red: best.red / best.weight, green: best.green / best.weight,
                                blue: best.blue / best.weight)
    }

    static let colorThreshold = 0.12
    var hasColor: Bool { Self.hsb(red: red, green: green, blue: blue).saturation >= Self.colorThreshold }

    func wash(dark: Bool) -> Wash {
        let (hue, saturation, _) = Self.hsb(red: red, green: green, blue: blue)
        let color = Self.rgb(hue: hue, saturation: min(saturation, dark ? 0.6 : 0.4), brightness: dark ? 0.45 : 1)
        let base = dark ? 0.0 : 1.0, text = dark ? 1.0 : 0.0
        let strength = min(1, saturation / 0.2)
        let opacity = Self.clampedOpacity(color: color, base: (base, base, base), text: (text, text, text),
                                          starting: (dark ? 0.6 : 0.35) * strength)
        return Wash(red: color.0, green: color.1, blue: color.2, opacity: opacity)
    }

    static func clampedOpacity(color: (Double, Double, Double), base: (Double, Double, Double),
                               text: (Double, Double, Double), starting: Double,
                               floor: Double = minimumContrast) -> Double {
        func passes(_ opacity: Double) -> Bool {
            contrast(mix(base, color, opacity), text) >= floor
        }
        if passes(starting) { return starting }
        var low = 0.0, high = starting
        for _ in 0..<20 {
            let middle = (low + high) / 2
            if passes(middle) { low = middle } else { high = middle }
        }
        return low
    }

    static func mix(_ base: (Double, Double, Double), _ color: (Double, Double, Double),
                    _ opacity: Double) -> (Double, Double, Double) {
        (base.0 + (color.0 - base.0) * opacity, base.1 + (color.1 - base.1) * opacity,
         base.2 + (color.2 - base.2) * opacity)
    }

    static func luminance(_ color: (Double, Double, Double)) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.0) + 0.7152 * linear(color.1) + 0.0722 * linear(color.2)
    }

    static func contrast(_ first: (Double, Double, Double), _ second: (Double, Double, Double)) -> Double {
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func hsb(red: Double, green: Double, blue: Double) -> (hue: Double, saturation: Double, brightness: Double) {
        let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
        guard delta > 0 else { return (0, 0, high) }
        var hue: Double
        if high == red { hue = (green - blue) / delta }
        else if high == green { hue = 2 + (blue - red) / delta }
        else { hue = 4 + (red - green) / delta }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, delta / high, high)
    }

    static func rgb(hue: Double, saturation: Double, brightness: Double) -> (Double, Double, Double) {
        let sector = (hue - floor(hue)) * 6
        let index = Int(sector) % 6, fraction = sector - floor(sector)
        let p = brightness * (1 - saturation), q = brightness * (1 - saturation * fraction)
        let t = brightness * (1 - saturation * (1 - fraction))
        switch index {
        case 0: return (brightness, t, p)
        case 1: return (q, brightness, p)
        case 2: return (p, brightness, t)
        case 3: return (p, q, brightness)
        case 4: return (t, p, brightness)
        default: return (brightness, p, q)
        }
    }

    static func shown(_ tint: HonbakoCoverTint?, increasedContrast: Bool, reduceTransparency: Bool) -> HonbakoCoverTint? {
        increasedContrast || reduceTransparency ? nil : tint
    }

    static func fade(reduceMotion: Bool) -> Double? {
        reduceMotion ? nil : fadeDuration
    }
}

@MainActor
final class HonbakoCoverTintCache {
    static let shared = HonbakoCoverTintCache()

    enum Lookup: Equatable {
        case pending
        case ready(HonbakoCoverTint?)

        var tint: HonbakoCoverTint? { if case .ready(let tint) = self { tint } else { nil } }
    }

    private struct Cover: @unchecked Sendable { let image: CGImage }
    private var tints: [AnyHashable: HonbakoCoverTint?] = [:]
    private var order: [AnyHashable] = []
    private let limit = 256

    func tint(for book: HonbakoBook, loader: HonbakoCoverArtworkLoader = .shared) async -> Lookup {
        let key = loader.coverIdentity(for: book)
        if let known = tints[key] { return .ready(known) }
        guard let image = loader.cachedCover(for: book)?.cgImage else { return .pending }
        return .ready(await read(image, for: key))
    }

    func known(for book: HonbakoBook, loader: HonbakoCoverArtworkLoader = .shared) -> Lookup {
        tints[loader.coverIdentity(for: book)].map { .ready($0) } ?? .pending
    }

    func tint(arrivingFor book: HonbakoBook, loader: HonbakoCoverArtworkLoader = .shared) async -> Lookup {
        guard let cover = await loader.arrivingCover(for: book) else { return .pending }
        let key = loader.coverIdentity(for: book)
        if let known = tints[key] { return .ready(known) }
        guard let image = cover.cgImage else { return .ready(nil) }
        return .ready(await read(image, for: key))
    }

    private func read(_ image: CGImage, for key: AnyHashable) async -> HonbakoCoverTint? {
        let cover = Cover(image: image)
        let tint = await Task.detached(priority: .utility) { HonbakoCoverTint.dominant(in: cover.image) }.value
        if tints[key] == nil {
            order.append(key)
            if order.count > limit { tints[order.removeFirst()] = nil }
        }
        tints[key] = .some(tint)
        return tint
    }
}
