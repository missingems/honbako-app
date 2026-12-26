import QuartzCore

final class HonbakoPileDisplayLinkTarget: NSObject {
    weak var view: HonbakoBookPileView?
    init(view: HonbakoBookPileView) { self.view = view }
    @objc func tick(_ link: CADisplayLink) { view?.simulationTick(link) }
}
