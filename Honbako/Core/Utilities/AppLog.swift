import Foundation
import os

enum AppLog {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Honbako", category: "App")

    static func note(_ text: String) { log.notice("\(text)") }
    static func problem(_ text: String) { log.error("\(text)") }
}
