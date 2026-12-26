import Foundation
import HonbakoKit

struct HonbakoOpenFailure: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case sourceMissing, sourceOff
        case personalServerMissing, personalServerSignIn, personalServerUnreachable
        case offline, slow
        case siteCheck
        case needsBrowser
        case noChapters, chapterRemoved, chapterLocked, languageUnavailable
        case generic
    }

    enum Recovery: String, CaseIterable, Sendable {
        case addSource, turnOnSource
        case addPersonalServer, signInToServer, openServerSettings

        var title: String {
            switch self {
            case .addSource: String(localized: "Open Extensions")
            case .turnOnSource: String(localized: "Turn On")
            case .addPersonalServer: String(localized: "Add Personal Server")
            case .signInToServer: String(localized: "Sign In")
            case .openServerSettings: String(localized: "Server Settings")
            }
        }
    }

    enum Cause: Equatable, Sendable {
        case sourceUnavailable
        case noChapters, chapterRemoved, chapterLocked, languageUnavailable
        case deadline
        case failed(Signal)
        case unknown
    }

    enum Signal: Equatable, Sendable {
        case offline, timedOut, unreachable, notSignedIn, noServer, siteCheck, needsBrowser, other
    }

    enum SourceFamily: Equatable, Sendable {
        case deviceExtension
        case personalServer
        case serverExtension
        case other

        var isPersonal: Bool { self == .personalServer || self == .serverExtension }
    }

    struct Context: Equatable, Sendable {
        var family: SourceFamily = .other
        var isDisabled = false
        var serverIsLoaded = true
        var isOffline = false
        var canAddSource = false
        var serverKey: String?
        var disabledKey: String?
    }

    let kind: Kind
    let recovery: Recovery?
    let offersRetry: Bool
    var serverKey: String?
    var disabledKey: String?
    var report: HonbakoProblemReport?

    init(cause: Cause, context: Context) {
        self.init(kind: Self.kind(cause: cause, context: context), context: context)
    }

    init(kind: Kind, context: Context = .init()) {
        self.kind = kind
        recovery = Self.recovery(for: kind, context: context)
        offersRetry = switch kind {
        case .chapterRemoved, .chapterLocked, .needsBrowser: false
        default: true
        }
        serverKey = context.serverKey
        disabledKey = context.disabledKey
    }

    static func kind(cause: Cause, context: Context) -> Kind {
        switch cause {
        case .sourceUnavailable:
            if context.isDisabled { return .sourceOff }
            switch context.family {
            case .personalServer: return .personalServerMissing
            case .serverExtension: return context.serverIsLoaded ? .sourceMissing : .personalServerMissing
            case .deviceExtension, .other: return .sourceMissing
            }
        case .noChapters: return .noChapters
        case .chapterRemoved: return .chapterRemoved
        case .chapterLocked: return .chapterLocked
        case .languageUnavailable: return .languageUnavailable
        case .deadline: return kind(signal: .timedOut, context: context)
        case .failed(let signal): return kind(signal: signal, context: context)
        case .unknown: return kind(signal: .other, context: context)
        }
    }

    private static func kind(signal: Signal, context: Context) -> Kind {
        if context.isOffline || signal == .offline { return .offline }
        if context.family.isPersonal {
            switch signal {
            case .notSignedIn: return .personalServerSignIn
            case .unreachable, .noServer: return .personalServerUnreachable
            default: break
            }
        }
        switch signal {
        case .timedOut: return .slow
        case .siteCheck: return .siteCheck
        case .needsBrowser: return .needsBrowser
        default: return .generic
        }
    }

    private static func recovery(for kind: Kind, context: Context) -> Recovery? {
        switch kind {
        case .sourceMissing: context.canAddSource ? .addSource : nil
        case .sourceOff: context.disabledKey == nil ? nil : .turnOnSource
        case .personalServerMissing: .addPersonalServer
        case .personalServerSignIn: context.serverKey == nil ? nil : .signInToServer
        case .personalServerUnreachable: context.serverKey == nil ? nil : .openServerSettings
        default: nil
        }
    }

    static func signal(for error: Error, ownSignals: [String: Signal] = Self.ownSignals) -> Signal {
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            case .timedOut: return .timedOut
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed,
                 .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .badURL, .unsupportedURL:
                return .unreachable
            case .userAuthenticationRequired: return .notSignedIn
            default: return .other
            }
        }
        if let error = error as? SourceError {
            switch error {
            case .unreachable: return .unreachable
            case .message("error.notSignedIn"): return .notSignedIn
            case .message("error.noServer"), .message("error.invalidAddress"): return .noServer
            case .message(let text): return ownSignals[text] ?? .other
            default: return .other
            }
        }
        return .other
    }

    static func refusesChapter(_ error: Error) -> Bool {
        switch signal(for: error) {
        case .notSignedIn: return true
        case .offline, .timedOut, .unreachable, .noServer, .siteCheck, .needsBrowser: return false
        case .other: break
        }
        guard case .message(let text)? = error as? SourceError else { return false }
        return blockedMessages.contains(text)
            || refusals.contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    private static let refusals = [
        #"^\s*(not found|gone|forbidden|unauthorized|locked)\W*$"#,
        #"\bhttp error (401|402|404|410|451)\b"#,
        #"\bchapter\b.*\b(locked|not found|removed|deleted|no longer)\b"#,
        #"\b(locked|premium|paid) chapter\b"#,
        #"\b(log|sign|logged|signed)[ -]?in\b"#
    ]

    private static var blockedMessages: Set<String> {
        #if HONBAKO_JAVA_EXTENSIONS
        [JavaExtensionConfig.blockedSourceMessage, JavaExtensionConfig.blockedExtensionMessage]
        #else
        []
        #endif
    }

    static func family(sourceKey: String) -> SourceFamily {
        if sourceKey.hasPrefix("java.") { return .deviceExtension }
        if personalServerKey(for: sourceKey) != nil {
            return sourceKey.contains(".src.") ? .serverExtension : .personalServer
        }
        return .other
    }

    static func personalServerKey(for sourceKey: String) -> String? {
        guard ["komga.", "kavita.", "suwayomi."].contains(where: sourceKey.hasPrefix) else { return nil }
        guard sourceKey.hasPrefix("suwayomi."), let range = sourceKey.range(of: ".src.", options: .backwards) else {
            return sourceKey
        }
        return String(sourceKey[..<range.lowerBound])
    }

    var title: String {
        switch kind {
        case .sourceMissing: String(localized: "Source Not Installed")
        case .sourceOff: String(localized: "Source Is Turned Off")
        case .personalServerMissing: String(localized: "Personal Server Not Set Up")
        case .personalServerSignIn: String(localized: "Sign In Again")
        case .personalServerUnreachable: String(localized: "Personal Server Isn’t Responding")
        case .offline: String(localized: "You’re Offline")
        case .slow: String(localized: "This Is Taking Too Long")
        case .noChapters: String(localized: "Nothing to Read Yet")
        case .chapterRemoved: String(localized: "Chapter No Longer Available")
        case .chapterLocked: String(localized: "Chapter Is Locked")
        case .languageUnavailable: String(localized: "Not in Your Language")
        case .siteCheck, .needsBrowser, .generic: String(localized: "Couldn’t Open This Book")
        }
    }

    var message: String {
        switch kind {
        case .sourceMissing: String(localized: "This book comes from a source that isn’t on this device anymore.")
        case .sourceOff: String(localized: "Turn it on to keep reading this book.")
        case .personalServerMissing: String(localized: "This book is on a Personal Server that isn’t set up on this device.")
        case .personalServerSignIn: String(localized: "Your Personal Server didn’t accept the saved sign-in.")
        case .personalServerUnreachable: String(localized: "Check that your Personal Server is on and its address is right.")
        case .offline: String(localized: "Connect to the internet and try again.")
        case .slow: String(localized: "The source didn’t answer in time.")
        case .noChapters: String(localized: "This book doesn’t have any chapters to read right now.")
        case .chapterRemoved: String(localized: "It was removed from its source. Choose another chapter.")
        case .chapterLocked: String(localized: "Its source keeps this chapter locked, and it isn’t downloaded.")
        case .languageUnavailable: String(localized: "No chapter in your reading language could be opened.")
        case .siteCheck: String(localized: "This site’s Cloudflare check didn’t pass. Try again, or try another network.")
        case .needsBrowser: String(localized: "This source only works in a web browser, so Honbako can’t read it.")
        case .generic: String(localized: "Something went wrong. Try again in a moment.")
        }
    }

    var primaryTitle: String? {
        recovery?.title ?? (offersRetry ? String(localized: "Try Again") : nil)
    }
}

enum HonbakoReaderOpeningOutcome {
    case ready(HonbakoReaderOpening)
    case failed(HonbakoOpenFailure)
}

extension HonbakoOpenFailure {
    static var ownSignals: [String: Signal] {
        #if HONBAKO_JAVA_EXTENSIONS
        [JavaExtensionRuntime.cloudflareMessage: .siteCheck, JavaExtensionRuntime.needsBrowserMessage: .needsBrowser]
        #else
        [:]
        #endif
    }

    @MainActor
    static func resolve(_ cause: Cause, sourceKey: String, error: Error? = nil) async -> HonbakoOpenFailure {
        var cause = cause
        if let error {
            AppLog.problem("Opening a book from \(sourceKey) failed: \(error)")
            if case .failed(.other) = cause { cause = .failed(signal(for: error)) }
        }
        let context = await context(sourceKey: sourceKey)
        var failure = HonbakoOpenFailure(cause: cause, context: context)
        if failure.kind == .generic {
            failure.report = await .make(.opening, sourceKey: sourceKey, family: context.family, error: error)
        }
        AppLog.note("Opening a book from \(sourceKey) ended as \(failure.kind.rawValue)")
        return failure
    }

    @MainActor
    static func context(sourceKey: String) async -> Context {
        var context = Context()
        context.family = family(sourceKey: sourceKey)
        let serverKey = personalServerKey(for: sourceKey)
        let disabled = Choices.sourcesOff.value
        context.disabledKey = [sourceKey, serverKey].compactMap { $0 }.first(where: disabled.contains)
        context.isDisabled = context.disabledKey != nil
        if let serverKey {
            context.serverIsLoaded = SourceList.isOpen(serverKey)
            if context.serverIsLoaded { context.serverKey = serverKey }
        }
        context.isOffline = Connection.now == .none
        switch context.family {
        case .deviceExtension:
            #if HONBAKO_JAVA_EXTENSIONS
            context.canAddSource = JavaExtensionRuntime.isAvailable
            #else
            break
            #endif
        case .serverExtension:
            context.canAddSource = HonbakoSourceScope.externalSourcesEnabled && context.serverIsLoaded
        case .personalServer, .other:
            break
        }
        return context
    }
}
