@testable import Honbako
import HonbakoKit
import Foundation
import Testing
import UIKit

@MainActor
struct HonbakoJapaneseProAccessTests {
    @Test("Free access cannot activate live Japanese guidance, even with a saved request")
    func verifiedAccessRequired() {
        let access = HonbakoJapaneseLearningPolicy(requested: true, hasPro: false)
        #expect(!access.enabled)
    }

    @Test("Purchasing Pro never turns the guide on by itself")
    func readersChoice() {
        #expect(!HonbakoJapaneseLearningPolicy(requested: false, hasPro: true).enabled)
        #expect(HonbakoJapaneseLearningPolicy(requested: true, hasPro: true).enabled)
    }

    @Test("Pro revocation stops requested Japanese overlays and a new reader starts with guidance off")
    func revocationAndFreshReader() {
        let paid = HonbakoJapaneseLearningPolicy(requested: true, hasPro: true)
        let revoked = HonbakoJapaneseLearningPolicy(requested: true, hasPro: false)
        #expect(paid.enabled && !revoked.enabled)
        let manga = HonbakoKit.Manga(sourceKey: "pro-guide-test", key: "owned", title: "Owned Practice")
        let chapter = HonbakoKit.Chapter(key: "one", language: "ja")
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter)
        #expect(!reader.honbakoJapaneseLearningEnabled)
        #expect(!reader.honbakoJapaneseLearningPolicy.enabled)
        #expect(reader.presentedViewController == nil, "A free reader never presents a paywall automatically")
    }

    @Test("Romaji stays on for the one book it was turned on for, and needs Pro again each time")
    func choicePerBook() throws {
        let defaults = try #require(UserDefaults(suiteName: "romaji-choice")), other = MangaIdentifier(sourceKey: "local", mangaKey: "b")
        defer { defaults.removePersistentDomain(forName: "romaji-choice") }
        let book = MangaIdentifier(sourceKey: "local", mangaKey: "a")
        #expect(!HonbakoRomajiChoice.isOn(for: book, in: defaults))
        HonbakoRomajiChoice.set(true, for: book, in: defaults)
        #expect(HonbakoRomajiChoice.isOn(for: book, in: defaults) && !HonbakoRomajiChoice.isOn(for: other, in: defaults))
        HonbakoRomajiChoice.set(false, for: book, in: defaults)
        #expect(!HonbakoRomajiChoice.isOn(for: book, in: defaults))

        let owned = MangaIdentifier(sourceKey: "local", mangaKey: "romaji-kept")
        defer { HonbakoRomajiChoice.set(false, for: owned) }
        HonbakoRomajiChoice.set(true, for: owned)
        let reader = ReaderViewController(source: FilesSource.open(), manga: .init(sourceKey: "local", key: "romaji-kept", title: "Kept"),
                                          chapter: .init(key: "one"))
        #expect(reader.honbakoJapaneseLearningEnabled == HonbakoProStore.cachedHasPro)
        reader.honbakoSetJapaneseLearningEnabled(false)
        #expect(HonbakoRomajiChoice.isOn(for: owned) == !HonbakoProStore.cachedHasPro, "Without Pro the choice is kept for later")
    }
}
