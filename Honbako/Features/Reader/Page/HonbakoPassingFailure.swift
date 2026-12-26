import Foundation
import HonbakoKit
import Nuke

enum HonbakoPassingFailure {
    struct Unprepared: Error { let cause: any Error }

    static func isLikely(_ error: any Error) -> Bool {
        switch error {
        case let error as ImagePipeline.Error:
            switch error {
            case .dataLoadingFailed(let cause): return isLikely(cause)
            case .dataIsEmpty, .decodingFailed: return true
            default: return false
            }
        case DataLoader.Error.statusCodeUnacceptable(let status):
            return [401, 403, 408, 425, 429].contains(status) || status / 100 == 5
        case let error as Unprepared:
            return error.cause is CancellationError || isLikely(error.cause)
        case SourceError.unreachable: return true
        #if HONBAKO_APP && HONBAKO_JAVA_EXTENSIONS
        case SourceError.message(let words): return !JavaExtensionRuntime.isOwnMessage(words)
        #endif
        case let error as URLError:
            return [.networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed,
                    .badServerResponse, .cannotParseResponse, .zeroByteResource, .cannotDecodeContentData, .cannotDecodeRawData]
                .contains(error.code)
        default:
            #if HONBAKO_APP && HONBAKO_JAVA_EXTENSIONS
            return isPassingInJava(error as NSError)
            #else
            return false
            #endif
        }
    }

    #if HONBAKO_APP && HONBAKO_JAVA_EXTENSIONS
    private static func isPassingInJava(_ error: NSError) -> Bool {
        guard error.domain == HBJavaExtensionExecutorErrorDomain else { return false }
        if error.code == HBJavaExtensionExecutorError.queueFull.rawValue { return true }
        let words = error.localizedDescription
        return error.code == HBJavaExtensionExecutorError.javaException.rawValue
            && ["java.io.", "java.net.", "javax.net.ssl."].contains(where: words.contains)
            && JavaExtensionRuntime.challengedSite(in: error) == nil
            && !["needs a web browser", "failed: 404", "failed: 410", "error 404", "error 410"].contains(where: words.contains)
    }
    #endif
}
