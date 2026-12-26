import Foundation

enum HonbakoWelcomeGate {
    static let completionKey = "Honbako.Welcome.CompletedVersion"
    static let currentVersion = 2

    static func shouldPresent(completedVersion: Int, environment: [String: String]) -> Bool {
        completedVersion == 0 && environment["XCTestConfigurationFilePath"] == nil
    }

    static func completionVersion(from previous: Int) -> Int {
        max(previous, currentVersion)
    }
}
