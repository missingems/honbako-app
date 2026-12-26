@testable import Honbako
import Foundation
import HonbakoKit
import Testing
import UIKit

struct HonbakoOpenFailureTests {
    typealias Failure = HonbakoOpenFailure
    typealias Context = HonbakoOpenFailure.Context

    private func context(_ family: Failure.SourceFamily, _ change: (inout Context) -> Void = { _ in }) -> Context {
        var context = Context()
        context.family = family
        change(&context)
        return context
    }

    @Test("A source that isn't loaded is named for what is missing")
    func missingSource() {
        #expect(Failure.kind(cause: .sourceUnavailable, context: context(.deviceExtension)) == .sourceMissing)
        #expect(Failure.kind(cause: .sourceUnavailable, context: context(.other)) == .sourceMissing)
        #expect(Failure.kind(cause: .sourceUnavailable, context: context(.personalServer)) == .personalServerMissing)
        #expect(Failure.kind(cause: .sourceUnavailable, context: context(.serverExtension)) == .sourceMissing)
        #expect(Failure.kind(cause: .sourceUnavailable,
                             context: context(.serverExtension) { $0.serverIsLoaded = false }) == .personalServerMissing)
        #expect(Failure.kind(cause: .sourceUnavailable,
                             context: context(.personalServer) { $0.isDisabled = true }) == .sourceOff)
    }

    @Test("Personal Server failures open that server; other sources don't claim one")
    func personalServer() {
        for family in [Failure.SourceFamily.personalServer, .serverExtension] {
            #expect(Failure.kind(cause: .failed(.notSignedIn), context: context(family)) == .personalServerSignIn)
            #expect(Failure.kind(cause: .failed(.unreachable), context: context(family)) == .personalServerUnreachable)
            #expect(Failure.kind(cause: .failed(.noServer), context: context(family)) == .personalServerUnreachable)
            #expect(Failure.kind(cause: .failed(.timedOut), context: context(family)) == .slow)
            #expect(Failure.kind(cause: .failed(.unreachable), context: context(family) { $0.isOffline = true }) == .offline)
        }
        #expect(Failure.kind(cause: .failed(.notSignedIn), context: context(.other)) == .generic)
        #expect(Failure.kind(cause: .failed(.unreachable), context: context(.deviceExtension)) == .generic)
    }

    @Test("Network, deadline, chapter and unknown causes")
    func remainingCauses() {
        let plain = context(.other)
        #expect(Failure.kind(cause: .failed(.offline), context: plain) == .offline)
        #expect(Failure.kind(cause: .deadline, context: context(.other) { $0.isOffline = true }) == .offline)
        #expect(Failure.kind(cause: .deadline, context: plain) == .slow)
        #expect(Failure.kind(cause: .failed(.timedOut), context: plain) == .slow)
        #expect(Failure.kind(cause: .noChapters, context: plain) == .noChapters)
        #expect(Failure.kind(cause: .chapterRemoved, context: plain) == .chapterRemoved)
        #expect(Failure.kind(cause: .chapterLocked, context: plain) == .chapterLocked)
        #expect(Failure.kind(cause: .languageUnavailable, context: plain) == .languageUnavailable)
        #expect(Failure.kind(cause: .failed(.siteCheck), context: context(.deviceExtension)) == .siteCheck)
        #expect(Failure.kind(cause: .failed(.siteCheck), context: context(.deviceExtension) { $0.isOffline = true }) == .offline)
        #expect(Failure.kind(cause: .failed(.other), context: plain) == .generic)
        #expect(Failure.kind(cause: .unknown, context: plain) == .generic)
    }

    @Test("Thrown errors are read by type and fixed token, never by their text")
    func signals() {
        #expect(Failure.signal(for: URLError(.notConnectedToInternet)) == .offline)
        #expect(Failure.signal(for: URLError(.networkConnectionLost)) == .offline)
        #expect(Failure.signal(for: URLError(.timedOut)) == .timedOut)
        #expect(Failure.signal(for: URLError(.cannotConnectToHost)) == .unreachable)
        #expect(Failure.signal(for: URLError(.cannotFindHost)) == .unreachable)
        #expect(Failure.signal(for: URLError(.badServerResponse)) == .other)
        #expect(Failure.signal(for: SourceError.unreachable) == .unreachable)
        #expect(Failure.signal(for: SourceError.message("error.notSignedIn")) == .notSignedIn)
        #expect(Failure.signal(for: SourceError.message("error.noServer")) == .noServer)
        #expect(Failure.signal(for: SourceError.message("error.invalidAddress")) == .noServer)
        #expect(Failure.signal(for: SourceError.message("You are offline, not logged in, and need Pro")) == .other)
        #expect(Failure.signal(for: SourceError.unavailable) == .other)
        #expect(Failure.signal(for: CocoaError(.fileReadUnknown)) == .other)
        let own: [String: Failure.Signal] = ["checked": .siteCheck]
        #expect(Failure.signal(for: SourceError.message("checked"), ownSignals: own) == .siteCheck)
    }

    @Test("Only an answer about the chapter itself says it can't be read; a source in trouble says nothing")
    func refusals() {
        for text in ["error.notSignedIn", "Not Found", "Unauthorized", "Locked", "HTTP error 404", "HTTP error 410", "This chapter is locked.",
                     "Chapter 12 was removed", "Log in via WebView to read this", "You must be logged in"] {
            #expect(Failure.refusesChapter(SourceError.message(text)), "\(text)")
        }
        for text in ["error.unknown", "error.noServer", "Internal Server Error", "Service Unavailable", "HTTP error 503", "HTTP error 429",
                     "Unable to resolve host \"example.com\"", "unexpected end of stream", "This request was blocked by the site", ""] {
            #expect(!Failure.refusesChapter(SourceError.message(text)), "\(text)")
        }
        #expect(!Failure.refusesChapter(SourceError.unreachable))
        #expect(!Failure.refusesChapter(SourceError.unavailable))
        #expect(!Failure.refusesChapter(URLError(.notConnectedToInternet)))
        #expect(!Failure.refusesChapter(URLError(.badServerResponse)))
        #expect(!Failure.refusesChapter(CancellationError()))
        #if HONBAKO_JAVA_EXTENSIONS
        #expect(Failure.refusesChapter(SourceError.message(JavaExtensionConfig.blockedSourceMessage)))
        #expect(!Failure.refusesChapter(SourceError.message(JavaExtensionRuntime.cloudflareMessage)))
        #expect(Failure.signal(for: JavaExtensionRuntime.failure(errorType: "cloudflare", error: nil)) == .siteCheck)
        #expect(Failure.signal(for: JavaExtensionRuntime.failure(errorType: "java.lang.IllegalStateException", error: "No pages")) == .other)
        #endif
    }

    @Test("Source keys say where a book is read from")
    func families() {
        #expect(Failure.family(sourceKey: "java.123") == .deviceExtension)
        #expect(Failure.family(sourceKey: "komga.home") == .personalServer)
        #expect(Failure.family(sourceKey: "kavita.home") == .personalServer)
        #expect(Failure.family(sourceKey: "suwayomi.home") == .personalServer)
        #expect(Failure.family(sourceKey: "suwayomi.home.src.42") == .serverExtension)
        #expect(Failure.family(sourceKey: "local") == .other)
        #expect(Failure.personalServerKey(for: "suwayomi.home.src.42") == "suwayomi.home")
        #expect(Failure.personalServerKey(for: "komga.home") == "komga.home")
        #expect(Failure.personalServerKey(for: "java.123") == nil)
    }

    @Test("A recovery is offered only when it can be carried out")
    func recoveries() {
        #expect(Failure(kind: .sourceMissing).recovery == nil)
        #expect(Failure(kind: .sourceMissing).primaryTitle == "Try Again")
        #expect(Failure(kind: .sourceMissing, context: context(.deviceExtension) { $0.canAddSource = true }).recovery == .addSource)
        #expect(Failure(kind: .sourceOff).recovery == nil)
        #expect(Failure(kind: .sourceOff, context: context(.personalServer) { $0.disabledKey = "komga.home" }).recovery == .turnOnSource)
        #expect(Failure(kind: .personalServerMissing).recovery == .addPersonalServer)
        #expect(Failure(kind: .personalServerSignIn).recovery == nil)
        let server = context(.personalServer) { $0.serverKey = "komga.home" }
        #expect(Failure(kind: .personalServerSignIn, context: server).recovery == .signInToServer)
        #expect(Failure(kind: .personalServerUnreachable, context: server).recovery == .openServerSettings)
        for kind in [Failure.Kind.offline, .slow, .noChapters, .languageUnavailable, .siteCheck, .generic] {
            #expect(Failure(kind: kind).recovery == nil)
            #expect(Failure(kind: kind).primaryTitle == "Try Again")
        }
        for kind in [Failure.Kind.chapterRemoved, .chapterLocked] {
            #expect(Failure(kind: kind).primaryTitle == nil, "Trying the same chapter again can't help")
        }
    }

    @Test("Every failure reads like a person wrote it")
    func copy() {
        let banned = ["error", "honbako server", "remote server", "relay", "extension runtime", "aidoku", "keiyoushi",
                      "repository", "nserror", "urlerror", "code"]
        var full = Context()
        full.canAddSource = true
        full.serverKey = "komga.home"
        full.disabledKey = "komga.home"
        for kind in Failure.Kind.allCases {
            let failure = Failure(kind: kind, context: full)
            let words = failure.title.split(separator: " ")
            #expect((1...5).contains(words.count), "\(failure.title)")
            #expect(failure.message.hasSuffix("."))
            for text in [failure.title, failure.message, failure.primaryTitle ?? ""] {
                #expect(!text.contains("!") && !text.contains("'") && !text.contains("\n") && !text.contains("%"), "\(text)")
                for word in banned { #expect(!text.lowercased().contains(word), "\(text)") }
            }
        }
        for recovery in Failure.Recovery.allCases { #expect(!recovery.title.isEmpty) }
    }

    @Test("Each new sentence is translated in every language the app ships its own copy for")
    func translations() throws {
        var full = Context()
        full.canAddSource = true
        full.serverKey = "komga.home"
        full.disabledKey = "komga.home"
        var keys = Set(Failure.Recovery.allCases.map(\.title))
        for kind in Failure.Kind.allCases {
            let failure = Failure(kind: kind, context: full)
            keys.formUnion([failure.title, failure.message])
        }
        for language in ["en", "ja", "zh-Hans", "zh-Hant", "fr"] {
            let path = try #require(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil,
                                                    forLocalization: language))
            let table = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
            for key in keys {
                let value = table[key]
                #expect(value?.isEmpty == false, "\(language): \(key)")
                if language != "en" { #expect(value != key, "\(language) is untranslated: \(key)") }
            }
        }
    }

    @MainActor
    @Test("The failure block keeps to one region and leaves the cover room when it can")
    func layout() {
        typealias Loading = HonbakoReaderLoadingViewController
        for region in [CGRect(x: 24, y: 24, width: 418, height: 630), CGRect(x: 24, y: 24, width: 428, height: 621),
                       CGRect(x: 24, y: 24, width: 786, height: 1132)] {
            let layout = Loading.failureLayout(in: region, blockHeight: 190, canvasAspect: 0.68)
            let cover = try? #require(layout.cover)
            #expect(region.contains(layout.block))
            #expect(layout.block.width <= Loading.failureBlockWidth)
            if let cover {
                #expect(region.contains(cover))
                #expect(cover.maxY < layout.block.minY)
                #expect(abs(cover.width / cover.height - 0.68) < 0.001)
            }
        }
        let small = CGRect(x: 24, y: 24, width: 418, height: 630)
        let crowded = Loading.failureLayout(in: small, blockHeight: 580, canvasAspect: 0.68)
        #expect(crowded.cover == nil)
        #expect(small.contains(crowded.block))
        let overflowing = Loading.failureLayout(in: small, blockHeight: 900, canvasAspect: 0.68)
        #expect(overflowing.block.height == small.height)
    }

    @MainActor
    @Test("A shown failure has a header title, its message, one prominent action and Close")
    func shownFailure() {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "komga.home", key: "open-failure", title: "Failure book"))
        for size in [CGSize(width: 466, height: 678), CGSize(width: 951, height: 669)] {
            let loading = HonbakoReaderLoadingViewController(book: book)
            loading.loadViewIfNeeded()
            loading.view.frame = CGRect(origin: .zero, size: size)
            loading.view.layoutIfNeeded()
            var recovered: [HonbakoOpenFailure.Kind] = []
            var retries = 0
            loading.recover = { recovered.append($0.kind) }
            loading.retry = { retries += 1 }
            loading.showFailure(Failure(kind: .sourceOff, context: context(.personalServer) { $0.disabledKey = "komga.home" }))
            loading.view.setNeedsLayout()
            loading.view.layoutIfNeeded()
            let views = descendants(of: loading.view)
            let title = views.first { $0.accessibilityIdentifier == "HonbakoReader.Error" } as? UILabel
            #expect(title?.text == "Source Is Turned Off")
            #expect(title?.accessibilityTraits.contains(.header) == true)
            let block = views.first { $0.accessibilityIdentifier == "Honbako.Book.LoadingFailure" }
            #expect(block?.isHidden == false)
            if let block {
                #expect(loading.view.bounds.contains(block.frame))
                #expect(block.frame.width <= HonbakoReaderLoadingViewController.failureBlockWidth)
                #expect(block.frame.height > 100)
                #expect(!block.frame.intersects(loading.zoomSourceView.frame))
            }
            let primary = views.first { $0.accessibilityIdentifier == "Honbako.Book.LoadingPrimary" } as? UIButton
            #expect(primary?.configuration?.title == "Turn On")
            primary?.sendActions(for: .touchUpInside)
            #expect(recovered == [.sourceOff])
            #expect(retries == 0)
            #expect(views.contains { $0.accessibilityIdentifier == "Honbako.Book.LoadingClose" && !$0.isHidden })

            loading.showFailure(Failure(kind: .chapterRemoved))
            #expect(primary?.isHidden == true)
            loading.showFailure(Failure(kind: .offline))
            #expect(primary?.isHidden == false)
            primary?.sendActions(for: .touchUpInside)
            #expect(retries == 1)
            loading.showLoading()
            #expect(block?.isHidden == true)
        }
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
