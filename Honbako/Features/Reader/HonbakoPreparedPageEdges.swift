import Foundation
import ObjectiveC
import UIKit

final class HonbakoPreparedPageEdges: @unchecked Sendable {
    nonisolated(unsafe) private static var associationKey: UInt8 = 0
    private let lock = NSLock()
    private var colors: [String: HonbakoPageEdgeColors] = [:]
    private var contentKey: String?

    static let fullPage = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let commonCrops = [fullPage,
        CGRect(x: 0, y: 0, width: 0.5, height: 1),
        CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]

    static func cached(image: UIImage, crop: CGRect = fullPage) -> HonbakoPageEdgeColors? {
        guard let bitmap = image.cgImage ?? image.images?.first?.cgImage,
              let metadata = objc_getAssociatedObject(image, &associationKey) as? HonbakoPreparedPageEdges,
              metadata.lock.try() else { return nil }
        defer { metadata.lock.unlock() }
        let result = metadata.colors[HonbakoPageEdgeColors.cropIdentity(image: bitmap, orientation: image.imageOrientation, crop: crop)]
        if result != nil { HonbakoPageEdgeMetadataCache.shared.recordReadyViewRead() }
        return result
    }

    static func prepare(image: UIImage, crop: CGRect = fullPage, cacheIdentity: String? = nil,
                        strip: ((CGRect) -> CGImage?)? = nil) -> HonbakoPageEdgeColors? {
        guard let bitmap = image.cgImage ?? image.images?.first?.cgImage else { return nil }
        let metadata = metadata(for: image)
        metadata.lock.lock()
        defer { metadata.lock.unlock() }
        if let cacheIdentity {
            let key = "\(cacheIdentity)-\(bitmap.width)x\(bitmap.height)-\(image.imageOrientation.rawValue)"
            metadata.contentKey = key
            if let cached = HonbakoPageEdgeMetadataCache.shared.colors(for: key) { metadata.colors.merge(cached) { current, _ in current } }
        }
        if metadata.colors.count >= 32 {
            let commonKeys = Set(commonCrops.map {
                HonbakoPageEdgeColors.cropIdentity(image: bitmap, orientation: image.imageOrientation, crop: $0)
            })
            metadata.colors = metadata.colors.filter { commonKeys.contains($0.key) }
        }
        let wasEmpty = metadata.colors.isEmpty
        for region in commonCrops + [crop] {
            guard !Task.isCancelled else { return nil }
            let key = HonbakoPageEdgeColors.cropIdentity(image: bitmap, orientation: image.imageOrientation, crop: region)
            if metadata.colors[key] == nil {
                metadata.colors[key] = HonbakoPageEdgeColors.sample(image: bitmap, orientation: image.imageOrientation,
                                                                   crop: region, strip: strip)
            }
        }
        if wasEmpty, !metadata.colors.isEmpty { HonbakoPageEdgeMetadataCache.shared.recordPreparedImage() }
        if let key = metadata.contentKey { HonbakoPageEdgeMetadataCache.shared.store(metadata.colors, for: key) }
        return metadata.colors[HonbakoPageEdgeColors.cropIdentity(image: bitmap, orientation: image.imageOrientation, crop: crop)]
    }

    private static func metadata(for image: UIImage) -> HonbakoPreparedPageEdges {
        objc_sync_enter(image)
        defer { objc_sync_exit(image) }
        if let existing = objc_getAssociatedObject(image, &associationKey) as? HonbakoPreparedPageEdges { return existing }
        let metadata = HonbakoPreparedPageEdges()
        objc_setAssociatedObject(image, &associationKey, metadata, .OBJC_ASSOCIATION_RETAIN)
        return metadata
    }
}
