import Combine
import HonbakoKit
import SwiftUI
import UIKit

struct HonbakoVolumePickerView: View {
    @ObservedObject var model: HonbakoVolumeShelfModel
    @ObservedObject var opening: HonbakoGridOpeningState
    let anchors: HonbakoVolumeAnchors
    let openVolume: (HonbakoChapterSnapshot, HonbakoBookTransitionSource?) -> Void
    let close: () -> Void
    @State private var centered: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { geometry in
            let card = HonbakoVolumePickerLayout.cardWidth(in: geometry.size,
                                                           accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let width = geometry.size.width
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: HonbakoVolumePickerLayout.spacing) {
                    ForEach(model.volumes) { volume in
                        let key = volume.chapter.key
                        HonbakoVolumeTile(volume: volume, manga: model.book.manga,
                            artwork: model.artwork[key], seriesCover: model.seriesCover,
                            isLifted: isOpening(volume) || model.arrivingKeys.contains(key),
                            anchor: anchors.anchor(for: key)) { source in
                            openVolume(volume, source)
                        }
                        .equatable()
                        .frame(width: card)
                        .visualEffect { content, proxy in
                            let distance = abs(proxy.frame(in: .global).midX - width / 2)
                            let scale = 1 - min(distance / max(1, width), 0.5) * 0.24
                            return content.scaleEffect(scale, anchor: .center)
                        }
                        .task(id: key) { await model.loadArtwork(for: volume) }
                        .id(key)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centered, anchor: .center)
            .contentMargins(.horizontal, max(16, (width - card) / 2), for: .scrollContent)
            .scrollClipDisabled()
            .frame(height: HonbakoVolumePickerLayout.rowHeight(cardWidth: card))
            .accessibilityIdentifier("Honbako.Volumes.Picker")
            .accessibilityLabel(model.book.title)
            .accessibilityValue(model.countLabel)
            .frame(width: width, height: geometry.size.height)
        }
        .background { backdrop }
        .onChange(of: model.focusKey, initial: true) {
            if let key = model.focusKey { centered = key }
        }
        .task { await model.prepare() }
    }

    private var backdrop: some View {
        Rectangle()
            .fill(.regularMaterial)
            .overlay(Color.black.opacity(0.12))
            .ignoresSafeArea()
            .contentShape(.rect)
            .onTapGesture(perform: close)
            .accessibilityHidden(true)
    }

    private func isOpening(_ volume: HonbakoChapterSnapshot) -> Bool {
        opening.bookID == model.book.presentation.id && opening.chapterKey == volume.chapter.key
    }
}

enum HonbakoVolumePickerLayout {
    static let spacing: CGFloat = 22

    static func cardWidth(in size: CGSize, accessibilitySize: Bool) -> CGFloat {
        let aspect = CGFloat(HonbakoGridBookPose.coverAspect)
        let byWidth = size.width * (size.width > size.height ? 0.34 : 0.62)
        let labels: CGFloat = accessibilitySize ? 140 : 76
        let byHeight = max(0, size.height * 0.86 - labels) * aspect
        return max(96, min(byWidth, byHeight, 420))
    }

    static func rowHeight(cardWidth: CGFloat) -> CGFloat {
        cardWidth / CGFloat(HonbakoGridBookPose.coverAspect) + 76
    }
}

final class HonbakoVolumePickerViewController: UIViewController {
    let model: HonbakoVolumeShelfModel
    let anchors = HonbakoVolumeAnchors()
    var close: (() -> Void)?
    var openVolume: ((HonbakoChapterSnapshot, HonbakoBookTransitionSource?) -> Void)?
    private let opening: HonbakoGridOpeningState
    private var content: UIViewController?
    private weak var closeItem: UIBarButtonItem?
    private var observation: AnyCancellable?

    init(model: HonbakoVolumeShelfModel, opening: HonbakoGridOpeningState) {
        self.model = model
        self.opening = opening
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "Honbako.Volumes.Screen"
        view.accessibilityViewIsModal = true
        let host = UIHostingController(rootView: HonbakoVolumePickerView(model: model, opening: opening, anchors: anchors,
            openVolume: { [weak self] volume, source in
                guard let self, let openVolume else { source?.finish(); return }
                openVolume(volume, source)
            },
            close: { [weak self] in self?.close?() }))
        host.view.backgroundColor = .clear
        let closeItem = UIBarButtonItem(title: String(localized: "Close Series"), image: UIImage(systemName: "xmark"),
                                        primaryAction: UIAction { [weak self] _ in self?.close?() })
        closeItem.accessibilityIdentifier = "Honbako.Volumes.Close"
        host.navigationItem.leftBarButtonItem = closeItem
        self.closeItem = closeItem
        host.navigationItem.title = model.book.title
        host.navigationItem.largeTitleDisplayMode = .never
        content = host

        let navigation = UINavigationController(rootViewController: host)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.compactAppearance = appearance
        navigation.view.backgroundColor = .clear
        addChild(navigation)
        navigation.view.frame = view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigation.view)
        navigation.didMove(toParent: self)

        observation = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.updateSubtitle() }
        }
        updateSubtitle()
    }

    private func updateSubtitle() {
        guard #available(iOS 26.0, *) else { return }
        let count = model.volumes.count
        content?.navigationItem.subtitle = count > 0 ? model.countLabel : nil
    }

    func showsClose(_ shows: Bool) { closeItem?.isHidden = !shows }

    func reloadAfterReading(waitingFor pending: Task<Void, Never>?) {
        Task { [weak self] in
            await pending?.value
            await self?.model.reload()
        }
    }

    func tileFrames(for keys: [String], in container: UIView, waitingForLayout: Bool) async -> [String: CGRect] {
        await anchors.frames(for: keys, in: container, waitingForLayout: waitingForLayout) { [weak self] in
            self?.view.layoutIfNeeded()
        }
    }
}
