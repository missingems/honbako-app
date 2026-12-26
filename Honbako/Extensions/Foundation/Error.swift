import Foundation
import HonbakoKit

extension Error {
    func honbakoDescription() -> String {
        let key = if let error = self as? SourceError {
            switch error {
            case .message(let message): message
            case .unavailable: "error.notSupported"
            case .unreachable: "error.network"
            }
        } else if self is URLError {
            "error.network"
        } else if self is DecodingError {
            "error.unreadableAnswer"
        } else {
            "error.unknown"
        }
        return NSLocalizedString(key)
    }
}
