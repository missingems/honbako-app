import HonbakoKit
import Combine
import Foundation
import UIKit

@MainActor
final class HonbakoCoverDisplayModel: ObservableObject {
    struct Status: Codable, Equatable {
        var accessoryKind = "externalNonInteractive"
        var registered = false
        var available = false
        var enabled = false
        var sceneConnected = false
        var imageState = "notRequested"
        var cameraState = "notRequested"
        var hingePresent = false
        var hingeOpen = false
        var title = ""
        var sceneRole: String?
        var displayWidth: Double?
        var displayHeight: Double?
        var event = "initialized"
        var updatedAt = Date.now
    }

    @Published private(set) var image: UIImage?
    @Published private(set) var title = ""
    @Published private(set) var pose = HonbakoCoverDisplayPose(orientation: .portrait)
    private(set) var status = Status()
    var cameUp: (() -> Void)?
    private var shown: (book: MangaIdentifier, volume: String?)?
    private var imageTask: Task<Void, Never>?
    private let writesDiagnostics: Bool
    private let loadCover: Loader
    private let sharpen: Sharpener

    typealias Loader = @MainActor (HonbakoBook, HonbakoKit.Source?) async -> UIImage?
    typealias Sharpener = @MainActor (UIImage, String) async -> UIImage?

    init(writesDiagnostics: Bool = HonbakoProStore.personalFeaturesEnabled,
         loadCover: @escaping Loader = { await HonbakoCoverArtworkLoader.shared.loadDisplayCover(for: $0, source: $1) },
         sharpen: @escaping Sharpener = {
             try? await Task.sleep(for: .seconds(2))
             return await HonbakoSharperPictures.shared.cover($0, key: $1)
         }) {
        self.writesDiagnostics = writesDiagnostics
        self.loadCover = loadCover
        self.sharpen = sharpen
    }

    func prepare(_ book: HonbakoBook, source: HonbakoKit.Source?) {
        let volume = book.coverVolume?.key
        guard shown?.book != book.id || shown?.volume != volume else { return }
        imageTask?.cancel()
        let previous = shown?.book == book.id ? image : nil
        shown = (book.id, volume)
        title = book.title
        status.title = book.title
        image = HonbakoCoverArtworkLoader.shared.cachedCover(for: book) ?? previous
        status.imageState = image == nil ? "loading" : "ready"
        record("coverRequested")
        imageTask = Task { [weak self] in
            guard let load = self?.loadCover, let sharpen = self?.sharpen else { return }
            let loaded = await load(book, source)
            guard !Task.isCancelled, let self else { return }
            if let loaded { image = loaded }
            status.imageState = image == nil ? "unavailable" : "ready"
            record("coverResolved")
            guard let loaded, let sharper = await sharpen(loaded, "\(book.id)|\(volume ?? "")"), !Task.isCancelled else { return }
            image = sharper
            record("coverSharpened")
        }
    }

    func setRegistration(_ registered: Bool, enabled: Bool) {
        status.registered = registered
        status.enabled = enabled
        if !registered {
            imageTask?.cancel()
            imageTask = nil
            status.available = false
            status.sceneConnected = false
        }
        record(registered ? "registered" : "unregistered")
    }

    func setAvailability(_ available: Bool, enabled: Bool) {
        guard status.available != available || status.enabled != enabled else { return }
        status.available = available
        status.enabled = enabled
        record("availabilityChanged")
    }

    func setAccessoryKind(_ kind: String) {
        guard status.accessoryKind != kind else { return }
        status.accessoryKind = kind
        record("accessoryKindChanged")
    }

    func setCameraState(_ state: String) {
        guard status.cameraState != state else { return }
        status.cameraState = state
        record("cameraStateChanged")
    }

    func setHinge(present: Bool, open: Bool) {
        guard status.hingePresent != present || status.hingeOpen != open else { return }
        status.hingePresent = present
        status.hingeOpen = open
        record("hingeChanged")
    }

    func setScenePose(orientation: UIInterfaceOrientation) {
        let pose = HonbakoCoverDisplayPose(orientation: orientation)
        guard self.pose != pose else { return }
        self.pose = pose
    }

    func setSceneConnected(_ connected: Bool, role: String, size: CGSize? = nil) {
        status.sceneConnected = connected
        status.sceneRole = role
        if let size {
            status.displayWidth = Double(size.width)
            status.displayHeight = Double(size.height)
        }
        record(connected ? "sceneConnected" : "sceneDisconnected")
        if connected { cameUp?() }
    }

    func recordUnsupportedSystem() {
        record("requiresIOS27")
    }

    private func record(_ event: String) {
        status.event = event
        status.updatedAt = .now
        guard writesDiagnostics else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(status) else { return }
        let url = URL.documentsDirectory.appending(path: "HonbakoCoverDisplayStatus.json")
        try? data.write(to: url, options: .atomic)
    }

    deinit { imageTask?.cancel() }
}
