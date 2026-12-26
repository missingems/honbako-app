import HonbakoKit
import UIKit

struct HonbakoProblemReport: Equatable, Sendable {
    enum Action: String, Sendable {
        case opening = "Opening a book"
        case browsing = "Browsing a source"
        case nothingListed = "Browsing a source that listed nothing"
    }

    static let address = "jun@honbako.xyz"

    let sourceName: String
    let details: String

    init(_ action: Action, family: HonbakoOpenFailure.SourceFamily, sourceName: String?, version: String?, error: Error?,
         app: String = Self.app) {
        let isPersonal = family.isPersonal
        self.sourceName = isPersonal ? "Personal Server" : sourceName ?? "Unknown source"
        let place = switch family {
        case .deviceExtension: "on this device"
        case .personalServer: "a Personal Server"
        case .serverExtension: "an extension on a Personal Server"
        case .other: "built in"
        }
        details = [
            app,
            "\(action.rawValue): \([self.sourceName, isPersonal ? nil : version].compactMap { $0 }.joined(separator: " ")) (\(place))",
            "Error: \(error.map { Self.describe($0, isPersonal: isPersonal) } ?? "none was given")",
        ].joined(separator: "\n")
    }

    private static var app: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?", build = info["CFBundleVersion"] as? String ?? "?"
        return "Honbako \(version) (\(build)), iOS \(ProcessInfo.processInfo.operatingSystemVersion.text), \(HonbakoDeviceModel.identifier)"
    }

    static func describe(_ error: Error, isPersonal: Bool = false) -> String {
        if let error = error as? URLError { return "URLError \(error.code.rawValue)" }
        let type = String(describing: Swift.type(of: error))
        if isPersonal { return type }
        guard case .message(let text)? = error as? SourceError else { return clean("\(type) \(error)") }
        return clean(text)
    }

    static func clean(_ text: String) -> String {
        var text = text
        for (pattern, stand) in [
            (#"[A-Za-z][A-Za-z0-9+.-]*://[^\s"'<>]+"#, "(address)"),
            (#"[^\s"'<>@/]+@[^\s"'<>@/]+\.[A-Za-z]{2,}"#, "(email)"),
            (#"/(?:private|var|Users|tmp)/[^\s"'<>]+"#, "(file)"),
            (#"(?i)(?<=\b(?:host|connect to) )["“]?[^\s"”,:()]+["”]?(?::\d+)?"#, "(address)"),
            (#"\b\d{1,3}(?:\.\d{1,3}){3}\b(?::\d+)?"#, "(address)"),
            (#"(?i)\b(?:[a-z0-9-]+\.)+(?:home|local|lan|internal|arpa)\b(?!\.)(?::\d+)?"#, "(address)"),
            (#"(?<![\w/)])/[^\s"'<>]+"#, "(path)"),
            (#"[A-Za-z0-9_+/=-]{32,}"#, "(key)"),
            (#"\s+"#, " "),
        ] {
            text = text.replacingOccurrences(of: pattern, with: stand, options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.count > 300 ? text.prefix(300) + "…" : text
    }

    var body: String {
        String(localized: "What were you doing when this happened?") + "\n\n\n\n" + details
    }

    var mail: URL? {
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = Self.address
        mail.queryItems = [.init(name: "subject", value: "Honbako: \(sourceName)"), .init(name: "body", value: body)]
        return mail.url
    }

    @MainActor
    func write() {
        guard let mail else { return }
        UIApplication.shared.open(mail) { opened in
            guard !opened else { return }
            UIPasteboard.general.string = details
            let alert = UIAlertController(title: String(localized: "Report Copied"),
                                          message: String(localized: "Paste it into an email to \(Self.address)."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "general.ok"), style: .default))
            AppFront.top?.present(alert, animated: true)
        }
    }
}

private extension OperatingSystemVersion {
    var text: String { "\(majorVersion).\(minorVersion)" + (patchVersion > 0 ? ".\(patchVersion)" : "") }
}

extension HonbakoProblemReport {
    @MainActor
    static func make(_ action: Action, sourceKey: String, family: HonbakoOpenFailure.SourceFamily, error: Error?) async -> Self {
        let source = await SourceList.shared.source(sourceKey)
        var version = source.map { "v\($0.version)" }
        #if HONBAKO_JAVA_EXTENSIONS
        if let runner = source?.provider as? JavaExtensionRunner,
           let installed = JavaExtensionLibrary.installed().first(where: { $0.packageName == runner.packageName }) {
            version = "\(installed.versionName), \(runner.source.language)"
        }
        #endif
        return .init(action, family: family, sourceName: source?.name, version: version, error: error)
    }
}
