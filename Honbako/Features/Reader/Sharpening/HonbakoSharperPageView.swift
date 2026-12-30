import UIKit

@MainActor
final class HonbakoSharperPageView: UIImageView {
    var onChange: (() -> Void)?
    var onSetting: (() -> Void)?

    private let pictures: HonbakoSharperPictures
    private weak var page: UIImage?
    private var wanted: String?
    private var work: Task<Void, Never>?

    init(pictures: HonbakoSharperPictures = .shared) {
        self.pictures = pictures
        super.init(frame: .zero)
        contentMode = .scaleToFill
        isHidden = true
        NotificationCenter.default.addObserver(self, selector: #selector(settingChanged), name: .init(HonbakoSharperPictures.setting), object: nil)
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: name, object: nil)
        }
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    deinit { work?.cancel() }

    @objc nonisolated private func powerChanged() {
        Task { @MainActor [weak self] in
            guard let self, page != nil, wanted == nil, HonbakoSharperPictures.isOn, pictures.isAllowed() else { return }
            onSetting?()
        }
    }

    @objc private func settingChanged() {
        let wasShown = image != nil
        clear()
        if wasShown { onChange?() }
        onSetting?()
    }

    func follow(_ page: UIImage?, key: String?, in frame: CGRect, scale: CGFloat) {
        if self.page !== page { clear() }
        self.page = page
        if self.frame != frame { self.frame = frame }
        guard HonbakoSharperPictures.isOn, let page, let key, let picture = page.cgImage, page.imageOrientation == .up,
              page.images == nil, let enlarged = HonbakoPictureSharpener.scale(from: picture.width, toShow: frame.width * scale)
        else { return clear() }
        let step = (enlarged * 20).rounded(.up) / 20
        let name = "\(key)|\(step)"
        guard name != wanted else { return }
        wanted = name
        work?.cancel()
        if let ready = pictures.cached(name) {
            work = nil
            put(ready)
            onChange?()
            return
        }
        guard pictures.isAllowed() else { return wanted = nil }
        work = Task { [weak self, pictures] in
            await pictures.rest()
            guard !Task.isCancelled, let made = await pictures.sharper(picture, by: step, key: name) else { return }
            await pictures.rest()
            guard let self, wanted == name, !Task.isCancelled else { return }
            await show(made, fades: window != nil)
        }
    }

    func forget() {
        if let wanted { pictures.forget(wanted) }
        clear()
    }

    private func show(_ picture: UIImage, fades: Bool) async {
        put(picture)
        if fades, !UIAccessibility.isReduceMotionEnabled {
            alpha = 0
            UIView.animate(withDuration: 0.2, delay: 0, options: .allowUserInteraction) { self.alpha = 1 }
            try? await Task.sleep(for: .milliseconds(200))
            await pictures.rest()
        }
        if image === picture { onChange?() }
    }

    private func put(_ picture: UIImage) {
        image = picture
        isHidden = false
        alpha = 1
    }

    private func clear() {
        work?.cancel()
        (work, wanted) = (nil, nil)
        guard image != nil else { return }
        layer.removeAllAnimations()
        image = nil
        isHidden = true
    }
}
