@testable import Honbako
import Foundation
import HonbakoKit
import Testing
import UIKit

struct HonbakoCoverDisplayTests {
    @Test("Paid public and personal builds use the optional camera accessory only on hinged hardware")
    func cameraIsHingeOnlyInEveryBuild() {
        for personal in [false, true] {
            for hinge in [false, true] {
                let policy = HonbakoCoverCameraPolicy(personalBuild: personal, verifiedPro: true, hingePresent: hinge,
                    hingeOpen: true, readerPresented: true, coverEnabled: true, foreground: true)
                #expect(policy.usesCameraAccessory == hinge)
                #expect(policy.shouldRunCamera == hinge)
            }
        }
    }

    @Test("Hidden covers, closed folds, dismissed readers and backgrounding all stop the camera")
    func cameraStopsOutsideReading() {
        for personal in [false, true] {
            for closedGate in 0..<4 {
                let policy = HonbakoCoverCameraPolicy(personalBuild: personal, hingePresent: true,
                    hingeOpen: closedGate != 0, readerPresented: closedGate != 1,
                    coverEnabled: closedGate != 2, foreground: closedGate != 3)
                #expect(!policy.shouldRunCamera)
            }
        }
    }

    @MainActor
    @Test("Closing a reader withdraws its accessory and clears stale availability")
    func closingWithdrawsCover() {
        let model = HonbakoCoverDisplayModel(writesDiagnostics: false)
        model.setRegistration(true, enabled: true)
        model.setAvailability(true, enabled: true)
        model.setSceneConnected(true, role: "externalNonInteractive")
        #expect(model.status.sceneConnected && model.status.available && model.status.enabled)

        model.setRegistration(false, enabled: false)
        #expect(!model.status.registered && !model.status.available)
        #expect(!model.status.enabled && !model.status.sceneConnected)
        #expect(model.status.accessoryKind == "externalNonInteractive")
    }

    @MainActor
    @Test("Hiding the cover preserves system availability instead of pretending the display disconnected")
    func hiddenCoverPreservesAvailability() {
        let model = HonbakoCoverDisplayModel(writesDiagnostics: false)
        model.setRegistration(true, enabled: true)
        model.setAvailability(true, enabled: true)
        model.setAvailability(true, enabled: false)
        #expect(model.status.registered && model.status.available && !model.status.enabled)
        model.setAvailability(false, enabled: false)
        #expect(!model.status.available && !model.status.enabled)
    }

    @Test("Cover rotation preserves a portrait print without magnifying it to a landscape viewport")
    func counterRotatedPortraitPrint() {
        let portrait = CGSize(width: 390, height: 844)
        for orientation in [UIInterfaceOrientation.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight] {
            let pose = HonbakoCoverDisplayPose(orientation: orientation)
            let viewport = pose.swapsAxes ? CGSize(width: portrait.height, height: portrait.width) : portrait
            #expect(pose.printSize(in: viewport) == portrait,
                "The unrotated artwork always receives the same portrait-sized canvas, not a zoomed landscape crop")
            let print = CGRect(origin: .zero, size: pose.printSize(in: viewport))
            let rotated = print.applying(CGAffineTransform(rotationAngle: pose.rotation))
            #expect(abs(rotated.width - viewport.width) < 0.001)
            #expect(abs(rotated.height - viewport.height) < 0.001)
        }
        let left = HonbakoCoverDisplayPose(orientation: .landscapeLeft)
        let right = HonbakoCoverDisplayPose(orientation: .landscapeRight)
        #expect(left.rotation == -right.rotation, "Left and right rotations need opposite corrections")
    }

    @MainActor
    @Test("Repeated scene rotations restore the cover pose without clearing its image or connection")
    func rotationDoesNotReconnectAccessory() {
        let model = HonbakoCoverDisplayModel(writesDiagnostics: false)
        model.setSceneConnected(true, role: "externalNonInteractive", size: CGSize(width: 390, height: 844))
        for orientation in [UIInterfaceOrientation.landscapeLeft, .portraitUpsideDown, .landscapeRight, .portrait] {
            model.setScenePose(orientation: orientation)
            #expect(model.status.sceneConnected)
        }
        #expect(model.pose == HonbakoCoverDisplayPose(orientation: .portrait))
        #expect(model.status.imageState == "notRequested", "Rotation never reloads the artwork")
    }

    @Test("An enabled cover preference cannot start a public camera or accessory without verified Pro")
    func coverRequiresCurrentProAccess() {
        let free = HonbakoCoverCameraPolicy(personalBuild: false, verifiedPro: false,
            hingePresent: true, hingeOpen: true, readerPresented: true, coverEnabled: true, foreground: true)
        #expect(!free.hasAccess && !free.shouldEnableAccessory && !free.shouldRunCamera)
        let paid = HonbakoCoverCameraPolicy(personalBuild: false, verifiedPro: true,
            hingePresent: true, hingeOpen: true, readerPresented: true, coverEnabled: true, foreground: true)
        #expect(paid.hasAccess && paid.shouldEnableAccessory && paid.shouldRunCamera)
        let revoked = HonbakoCoverCameraPolicy(personalBuild: false, verifiedPro: false,
            hingePresent: true, hingeOpen: true, readerPresented: true, coverEnabled: true, foreground: true)
        #expect(!revoked.shouldRunCamera && !revoked.shouldEnableAccessory,
            "A revoked subscription stops both outputs even when the saved toggle is still on")
    }

    @Test("Personal cover access stays opt-in and a fresh installation starts with it off")
    func coverStartsOff() throws {
        let suite = "Honbako.CoverPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!HonbakoCoverDisplayPreferences.showCover(in: defaults))
        defaults.set(true, forKey: HonbakoCoverDisplayPreferences.showCoverKey)
        #expect(HonbakoCoverDisplayPreferences.showCover(in: defaults))
        let personalOff = HonbakoCoverCameraPolicy(personalBuild: true, verifiedPro: false,
            hingePresent: true, hingeOpen: true, readerPresented: true, coverEnabled: false, foreground: true)
        #expect(personalOff.hasAccess && !personalOff.shouldRunCamera && !personalOff.shouldEnableAccessory)
    }

    @Test("Manga cover overrides inherit, isolate by source, and restore the library default")
    func mangaCoverOverrides() throws {
        let suite = "Honbako.CoverOverrides.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = MangaIdentifier(sourceKey: "personal/server", mangaKey: "book.one")
        let sameKeyOtherServer = MangaIdentifier(sourceKey: "personal", mangaKey: "server/book.one")
        #expect(HonbakoCoverDisplayPreferences.mangaMode(for: first, in: defaults) == .libraryDefault)
        #expect(!HonbakoCoverDisplayPreferences.showCover(for: first, in: defaults))
        defaults.set(true, forKey: HonbakoCoverDisplayPreferences.showCoverKey)
        #expect(HonbakoCoverDisplayPreferences.showCover(for: first, in: defaults))
        HonbakoCoverDisplayPreferences.setMangaMode(.disabled, for: first, in: defaults)
        #expect(!HonbakoCoverDisplayPreferences.showCover(for: first, in: defaults))
        #expect(HonbakoCoverDisplayPreferences.showCover(for: sameKeyOtherServer, in: defaults))
        HonbakoCoverDisplayPreferences.setMangaMode(.enabled, for: first, in: defaults)
        defaults.set(false, forKey: HonbakoCoverDisplayPreferences.showCoverKey)
        #expect(HonbakoCoverDisplayPreferences.showCover(for: first, in: defaults))
        #expect(!HonbakoCoverDisplayPreferences.showCover(for: sameKeyOtherServer, in: defaults))
        HonbakoCoverDisplayPreferences.setMangaMode(.libraryDefault, for: first, in: defaults)
        #expect(!HonbakoCoverDisplayPreferences.showCover(for: first, in: defaults))
        #expect(!HonbakoCoverDisplayPreferences.showCover(in: defaults), "Overrides never rewrite the library default")
    }

    @MainActor
    @Test("A volume whose large cover can't be had keeps its small one, and wears the series' only without either")
    func largeCoverMissing() async throws {
        func picture(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { color.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 60)) }
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "series-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try #require(picture(.gray).pngData()).write(to: file)
        let manga = HonbakoKit.Manga(sourceKey: FilesSource.key, key: UUID().uuidString, title: "Series", cover: file.absoluteString)
        let volumes = (1...2).map { HonbakoKit.Chapter(key: "gone-\($0)", volumeNumber: Float($0)) }
        let books = volumes.map { HonbakoBook(manga: manga, reading: $0, of: volumes) }
        let loader = HonbakoCoverArtworkLoader(), small = picture(.green)
        loader.retainVisibleCover(small, for: books[0], request: try #require(await loader.coverRequest(for: books[0])))
        #expect(await loader.loadDisplayCover(for: books[0], source: nil) === small)
        let series = await loader.loadDisplayCover(for: books[1], source: nil)
        #expect(series != nil && series !== small)
    }

    @MainActor
    @Test("The outer display wears the volume being read, and the next one once its cover is there", .timeLimit(.minutes(1)))
    func followsTheVolume() async throws {
        var asked: [String?] = []
        var covers: [String: UIImage] = ["v1": UIImage(), "v2": UIImage()]
        var gate: HonbakoCoverBatchCompletion?
        let model = HonbakoCoverDisplayModel(writesDiagnostics: false) { book, _ in
            asked.append(book.coverVolume?.key)
            await gate?.wait()
            return covers[book.coverVolume?.key ?? "series"]
        }
        func settle(_ count: Int) async throws {
            while asked.count < count || model.status.imageState == "loading" { try await Task.sleep(for: .milliseconds(10)) }
        }
        let manga = HonbakoKit.Manga(sourceKey: FilesSource.key, key: "display-\(UUID().uuidString)", title: "One")
        let volumes = (1...3).map { HonbakoKit.Chapter(key: "v\($0)", volumeNumber: Float($0)) }
        model.prepare(HonbakoBook(manga: manga, reading: volumes[0], of: []), source: nil)
        try await settle(1)
        #expect(model.image == nil)
        model.prepare(HonbakoBook(manga: manga, reading: volumes[0], of: volumes), source: nil)
        try await settle(2)
        #expect(model.image === covers["v1"])
        model.prepare(HonbakoBook(manga: manga, reading: volumes[0], of: volumes), source: nil)
        gate = HonbakoCoverBatchCompletion()
        model.prepare(HonbakoBook(manga: manga, reading: volumes[1], of: volumes), source: nil)
        while asked.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.image === covers["v1"], "Never blank between two volumes")
        gate?.finish()
        while model.image !== covers["v2"] { try await Task.sleep(for: .milliseconds(10)) }
        #expect(asked == [nil, "v1", "v2"])
        covers = [:]
        model.prepare(HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: "other-\(UUID().uuidString)", title: "Other"),
                                  reading: volumes[0], of: volumes), source: nil)
        #expect(model.image == nil && model.title == "Other")
    }

    @MainActor
    @Test("The outer display shows the cover at once, then a sharper one, and never one of the volume before", .timeLimit(.minutes(1)))
    func sharpensTheCover() async throws {
        let plain = ["v1": UIImage(), "v2": UIImage()], sharp = UIImage()
        let gate = HonbakoCoverBatchCompletion()
        let model = HonbakoCoverDisplayModel(writesDiagnostics: false) { book, _ in
            plain[book.coverVolume?.key ?? ""]
        } sharpen: { cover, _ in
            guard cover === plain["v1"] else { return nil }
            await gate.wait()
            return sharp
        }
        let manga = HonbakoKit.Manga(sourceKey: FilesSource.key, key: "sharp-\(UUID().uuidString)", title: "One")
        let volumes = (1...2).map { HonbakoKit.Chapter(key: "v\($0)", volumeNumber: Float($0)) }
        model.prepare(HonbakoBook(manga: manga, reading: volumes[0], of: volumes), source: nil)
        while model.image == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.image === plain["v1"])
        model.prepare(HonbakoBook(manga: manga, reading: volumes[1], of: volumes), source: nil)
        while model.image !== plain["v2"] { try await Task.sleep(for: .milliseconds(10)) }
        gate.finish()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.image === plain["v2"])
        model.prepare(HonbakoBook(manga: manga, reading: volumes[0], of: volumes), source: nil)
        while model.image !== sharp { try await Task.sleep(for: .milliseconds(10)) }
    }
}
