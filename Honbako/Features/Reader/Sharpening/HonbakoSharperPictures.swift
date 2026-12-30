import CryptoKit
import UIKit
import VideoToolbox

@MainActor
final class HonbakoSharperPictures {
    static let shared = HonbakoSharperPictures()
    static let setting = "Reader.sharpenPages"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: setting) }

    typealias Maker = @Sendable (CGImage, CGFloat) async -> CGImage?

    private final class Job {
        let task: Task<UIImage?, Never>
        var waiting = 0
        init(_ task: Task<UIImage?, Never>) { self.task = task }
    }

    private let make: Maker
    private let kept = NSCache<NSString, UIImage>()
    private var jobs: [String: Job] = [:]

    var isStill: () -> Bool = { true }

    func rest() async {
        var still = 0
        while still < 3, !Task.isCancelled {
            still = isStill() ? still + 1 : 0
            if still < 3 { try? await Task.sleep(for: .milliseconds(50)) }
        }
    }

    init(make: @escaping Maker = { picture, scale in
        await HonbakoPictureSharpener.shared.sharpened(picture, by: scale) {
            guard await !HonbakoSharperPictures.shared.isStill() else { return }
            await HonbakoSharperPictures.shared.rest()
        }
    }) {
        self.make = make
        kept.totalCostLimit = 120 << 20
    }

    static var hasPower: Bool {
        !ProcessInfo.processInfo.isLowPowerModeEnabled && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    var isAllowed: () -> Bool = { HonbakoSharperPictures.hasPower }

    func cached(_ key: String) -> UIImage? { kept.object(forKey: key as NSString) }

    func sharper(_ picture: CGImage, by scale: CGFloat, key: String) async -> UIImage? {
        if let hit = cached(key) { return hit }
        let job = jobs[key] ?? {
            let job = Job(Task { [make] in await make(picture, scale).map { UIImage(cgImage: $0) } })
            jobs[key] = job
            return job
        }()
        job.waiting += 1
        let made = await withTaskCancellationHandler { await job.task.value } onCancel: {
            Task { @MainActor in self.leave(job, key: key) }
        }
        if jobs[key] === job { jobs[key] = nil }
        guard let made, !Task.isCancelled else { return nil }
        kept.setObject(made, forKey: key as NSString, cost: made.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        return made
    }

    private func leave(_ job: Job, key: String) {
        job.waiting -= 1
        guard job.waiting == 0 else { return }
        job.task.cancel()
        if jobs[key] === job { jobs[key] = nil }
    }

    func forget(_ key: String) { kept.removeObject(forKey: key as NSString) }

    func forgetAll() { kept.removeAllObjects() }

    nonisolated static let outerDisplay = CGSize(width: 1398, height: 2034)

    func cover(_ cover: UIImage) async -> UIImage? {
        guard isAllowed() else { return nil }
        guard let picture = cover.cgImage, cover.imageOrientation == .up else { return nil }
        let width = min(Self.outerDisplay.width, Self.outerDisplay.height * CGFloat(picture.width) / CGFloat(max(1, picture.height)))
        guard let scale = HonbakoPictureSharpener.scale(from: picture.width, toShow: width) else { return nil }
        guard let print = await Task.detached(priority: .utility, operation: { Self.fingerprint(of: picture) }).value else { return nil }
        return await sharper(picture, by: scale, key: "cover|\(print)|\(picture.width)x\(picture.height)")
    }

    nonisolated private static func fingerprint(of picture: CGImage) -> String? {
        let width = 48, height = 72
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data else { return nil }
        context.interpolationQuality = .medium
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        return SHA256.hash(data: Data(bytes: pixels, count: width * height * 4)).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class HonbakoSharpeningModel: ObservableObject {
    static let shared = HonbakoSharpeningModel()
    @Published private(set) var isDownloading = false

    func fetch() {
        #if !targetEnvironment(simulator)
        guard !isDownloading, #available(iOS 26.0, *), let setup = HonbakoPictureSharpener.setup(),
              setup.configurationModelStatus != .ready else { return }
        isDownloading = true
        setup.downloadConfigurationModel { error in
            if let error { AppLog.problem("The upscaler couldn't be downloaded: \(error)") }
            Task { @MainActor in
                self.isDownloading = false
                guard error == nil else { return }
                HonbakoSharperPictures.shared.forgetAll()
                NotificationCenter.default.post(name: .init(HonbakoSharperPictures.setting), object: nil)
            }
        }
        #endif
    }
}
