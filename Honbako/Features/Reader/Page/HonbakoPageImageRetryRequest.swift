import Foundation
import Nuke

enum HonbakoPageImageRetryRequest {
    static func make(from request: ImageRequest) -> ImageRequest {
        var retry = request
        if var transport = request.urlRequest {
            transport.cachePolicy = .reloadIgnoringLocalCacheData
            retry = ImageRequest(urlRequest: transport, processors: request.processors,
                priority: request.priority, options: request.options, userInfo: request.userInfo)
            retry.imageID = request.imageID
            retry.scale = request.scale
            retry.thumbnail = request.thumbnail
        }
        retry.options.insert(.reloadIgnoringCachedData)
        return retry
    }
}
