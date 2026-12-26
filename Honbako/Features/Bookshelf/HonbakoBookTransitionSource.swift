import SwiftUI
import UIKit

@MainActor
final class HonbakoBookTransitionSource {
    let view: UIView
    let coverArtwork: UIImage?
    let closedPose: HonbakoGridBookPose?
    private var cleanup: (() -> Void)?
    private let capturedFrame: CGRect?
    private let capturedViewport: CGSize?
    private let replacementView: (() -> UIView?)?

    init(view: UIView, coverArtwork: UIImage? = nil, closedPose: HonbakoGridBookPose? = nil, capturedFrame: CGRect? = nil, capturedViewport: CGSize? = nil, replacementView: (() -> UIView?)? = nil, cleanup: @escaping () -> Void = {}) {
        self.view = view
        self.coverArtwork = coverArtwork
        self.closedPose = closedPose
        self.capturedFrame = capturedFrame
        self.capturedViewport = capturedViewport
        self.replacementView = replacementView
        self.cleanup = cleanup
        view.accessibilityIdentifier = "Honbako.Book.ZoomSource"
    }

    var currentView: UIView? {
        if let current = replacementView?(), current.window != nil { return current }
        return view.superview
    }

    func finish() {
        let action = cleanup
        cleanup = nil
        action?()
    }

    func frame(in container: UIView) -> CGRect? {
        if let current = replacementView?(), current.window != nil {
            return current.convert(current.bounds, to: container)
        }
        if view.window != nil { return view.convert(view.bounds, to: container) }
        guard let capturedFrame, let capturedViewport, let window = container.window else { return nil }
        let scaleX = window.bounds.width / max(1, capturedViewport.width)
        let scaleY = window.bounds.height / max(1, capturedViewport.height)
        let rect = CGRect(x: capturedFrame.minX * scaleX, y: capturedFrame.minY * scaleY,
                          width: capturedFrame.width * scaleX, height: capturedFrame.height * scaleY)
        return window.convert(rect, to: container)
    }

    static func capture(_ anchor: UIView, replacementView: (() -> UIView?)? = nil) -> HonbakoBookTransitionSource? {
        guard let window = anchor.window, !anchor.bounds.isEmpty else { return nil }
        let rect = anchor.convert(anchor.bounds, to: window)
        guard rect.width > 1, rect.height > 1 else { return nil }
        let provider = anchor as? HonbakoGridBookArtworkProviding
        provider?.ensurePrint()
        let image: UIImage
        if let rendered = (anchor as? UIImageView)?.image { image = rendered }
        else if provider != nil { return nil }
        else {
            image = UIGraphicsImageRenderer(size: rect.size).image { context in
                context.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
        }
        provider?.beginBookTransition()
        let proxy = UIImageView(image: image)
        proxy.contentMode = anchor.contentMode
        proxy.clipsToBounds = anchor.clipsToBounds
        proxy.frame = anchor.bounds
        proxy.isUserInteractionEnabled = false
        anchor.addSubview(proxy)
        return HonbakoBookTransitionSource(view: proxy, coverArtwork: provider?.coverArtwork, closedPose: provider?.renderedBookPose,
            capturedFrame: rect, capturedViewport: window.bounds.size, replacementView: replacementView) { [weak proxy, weak provider] in
            proxy?.removeFromSuperview()
            provider?.endBookTransition()
        }
    }
}

struct HonbakoBookZoomTarget: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.accessibilityIdentifier = "Honbako.Book.ZoomTarget"
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

@MainActor
final class HonbakoBookSourceAnchor {
    weak var view: UIView?
}

struct HonbakoBookSourceView: UIViewRepresentable {
    let anchor: HonbakoBookSourceAnchor
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
}
