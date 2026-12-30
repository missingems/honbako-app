import UIKit

@MainActor
final class TextPagePrints {
    typealias Draws = @Sendable () -> UIImage

    private let strips = NSCache<NSNumber, UIImage>()
    private let hovers = NSCache<NSNumber, UIImage>()
    private var passed: [Int: UIImage] = [:]
    private var passing: Task<Void, Never>?
    private var edition = 0

    init() {
        strips.totalCostLimit = 16 << 20
        hovers.totalCostLimit = 32 << 20
    }

    func forget() {
        edition += 1
        strips.removeAllObjects()
        hovers.removeAllObjects()
        forgetPassed()
    }

    func forgetPassed() {
        passing?.cancel()
        passing = nil
        passed = [:]
    }

    func kept(_ page: Int, large: Bool) -> UIImage? { (large ? hovers : strips).object(forKey: page as NSNumber) }

    func print(_ page: Int, large: Bool, draws: @escaping Draws) async -> UIImage? {
        if let kept = kept(page, large: large) { return kept }
        if large { try? await Task.sleep(for: .milliseconds(40)) }
        guard !Task.isCancelled else { return nil }
        let asked = edition
        let job = Task.detached(priority: .userInitiated) { () -> UIImage? in Task.isCancelled ? nil : draws() }
        let made = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
        guard let made, asked == edition else { return nil }
        (large ? hovers : strips).setObject(made, forKey: page as NSNumber, cost: Self.cost(of: made))
        return made
    }

    static func cost(of image: UIImage) -> Int { image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0 }

    static let passedPixels = HonbakoPassedPages.pixelSize

    func pass(_ pages: [Int], near: ClosedRange<Int>, soon: Bool, isStill: @escaping @MainActor () -> Bool,
              draws: @escaping @MainActor (Int) -> Draws?) {
        passed = passed.filter { near.contains($0.key) }
        passing?.cancel()
        let missing = pages.filter { passed[$0] == nil }
        guard !missing.isEmpty else { return passing = nil }
        passing = Task { [weak self] in
            if !soon {
                try? await Task.sleep(for: .milliseconds(350))
                while !Task.isCancelled, !isStill() { try? await Task.sleep(for: .milliseconds(200)) }
            }
            let abreast = soon ? 4 : 1
            for start in stride(from: 0, to: missing.count, by: abreast) {
                guard !Task.isCancelled else { return }
                let jobs = missing[start..<min(start + abreast, missing.count)].compactMap { page in
                    draws(page).map { draw -> (Int, Task<UIImage, Never>) in
                        (page, Task.detached(priority: soon ? .userInitiated : .utility) { () -> UIImage in draw() })
                    }
                }
                for (page, job) in jobs {
                    let made = await job.value
                    guard let self, !Task.isCancelled else { return }
                    passed[page] = made
                }
            }
            guard let self, !Task.isCancelled else { return }
            passing = nil
        }
    }

    var isPassing: Bool { passing != nil }

    func passed(_ pages: [Int]) -> [UIImage] {
        Array(pages.lazy.map { self.passed[$0] }.prefix { $0 != nil }.compactMap { $0 })
    }
}
