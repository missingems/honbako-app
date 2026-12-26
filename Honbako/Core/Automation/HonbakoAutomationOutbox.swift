import Foundation

enum HonbakoAutomationOutbox {
    enum Disposition: Equatable {
        case retry
        case drop
        case fail(String)
    }

    static let unsentResult = "Honbako couldn’t send this result. Try the request again."

    static func disposition(status: Int, update: HonbakoAutomationModels.JobUpdate) -> Disposition {
        switch status {
        case 404, 409: return .drop
        case 408, 429: return .retry
        case 400..<500: return ["failed", "rejected"].contains(update.status) ? .drop : .fail(unsentResult)
        default: return .retry
        }
    }
}
