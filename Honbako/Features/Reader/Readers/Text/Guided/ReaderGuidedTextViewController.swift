import HonbakoKit
import SwiftUI
import UIKit

final class ReaderGuidedTextViewController: BaseObservingViewController, PartedScreen {
    typealias ChapterEnd = ReaderPagedTextViewController.ChapterTransitionViewController

    let pageList: ChapterPages
    weak var host: PageScreenHost?
    var readingMode: ReadingMode = .ltr

    let place: GuidedPlace
    private(set) var contents: [ReaderTextLayout.ContentsEntry] = []

    private lazy var stage = UIHostingController(rootView: GuidedTextView(place: place))
    private let spoken = SpokenSentence()
    private let back = UIControl(), on = UIControl()
    private let play = UIButton(configuration: .plain())
    private var playFoot: NSLayoutConstraint?

    private var chapter: HonbakoKit.Chapter?
    private var writing: String?
    private var landing = 0.0
    private var end: ChapterEnd?
    private var hasFinished = false
    private var lastStep: ContinuousClock.Instant?
    private var generation = 0
    private var opening: Task<Void, Never>?
    private var setting: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var playing: Task<Void, Never>?
    private var setFor: Request?

    private struct Request: Equatable {
        let style: TypeStyle
        let column: CGSize
        let ink: UIColor
        let isBold: Bool
    }

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga, unit: GuidedPlace.Unit) {
        pageList = ChapterPages(source: source, manga: manga)
        place = GuidedPlace(unit)
        super.init()
    }

    override func buildScreen() {
        addChild(stage)
        stage.safeAreaRegions = []
        stage.view.isUserInteractionEnabled = false
        stage.view.accessibilityElementsHidden = true
        stage.view.frame = view.bounds
        stage.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(stage.view)
        stage.didMove(toParent: self)

        for (side, action) in [(back, #selector(backTapped)), (on, #selector(onTapped))] {
            side.isAccessibilityElement = false
            side.addTarget(self, action: action, for: .touchUpInside)
            view.addSubview(side)
        }
        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }

        play.addAction(UIAction { [weak self] _ in self?.togglePlaying() }, for: .primaryActionTriggered)
        play.accessibilityIdentifier = "Honbako.Reader.Guided.Play"
        play.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(play)
        let foot = play.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        playFoot = foot
        NSLayoutConstraint.activate([foot, play.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                     play.widthAnchor.constraint(equalToConstant: 52), play.heightAnchor.constraint(equalToConstant: 52)])

        spoken.step = { [weak self] forward in self?.step(forward: forward) }
        view.addSubview(spoken)
        view.accessibilityElements = [spoken, play]
        applyTheme()
        updatePlay()
    }

    override func observe() {
        for key in ["Reader.textFontFamily", "Reader.textFontSize", "Reader.textLineSpacing", "Reader.textHorizontalPadding", ReadingPaper.setting] {
            addObserver(forName: key) { [weak self] _ in
                self?.applyTheme()
                self?.setText(after: .milliseconds(180))
            }
        }
        addObserver(forName: UIApplication.willResignActiveNotification) { [weak self] _ in self?.pause() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layOutSides()
        end?.view.frame = view.bounds
        spoken.frame = room
        place.room = room
        playFoot?.constant = -foot
        setText(after: setFor == nil ? .zero : .milliseconds(120))
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pause()
    }

    private var room: CGRect {
        let margin = CGFloat(UserDefaults.standard.double(forKey: "Reader.textHorizontalPadding"))
        var clear = HonbakoDisplayCanvas.sideColumnInsets(in: view) ?? .zero
        if clear == .zero, let window = view.window { (clear.left, clear.right) = (window.safeAreaInsets.left, window.safeAreaInsets.right) }
        let across = view.bounds.inset(by: clear)
        let width = min(640, across.width - 2 * margin), top = min(77, view.bounds.height * 0.11)
        return CGRect(x: across.midX - width / 2, y: top, width: max(0, width),
                      height: max(0, view.bounds.height - foot - 52 - top))
    }

    private func layOutSides() {
        let bounds = view.bounds, third = bounds.width / 3
        back.frame = CGRect(x: 0, y: 0, width: third, height: bounds.height)
        on.frame = place.isPlaying ? bounds : CGRect(x: bounds.width - third, y: 0, width: third, height: bounds.height)
    }

    private var foot: CGFloat {
        let barsAreBelow = view.bounds.height > 500 && HonbakoDisplayCanvas.sideColumnEdge(in: view) == nil
        return max(16, view.window?.safeAreaInsets.bottom ?? 0) + (barsAreBelow ? 104 : 12)
    }

    private func applyTheme() {
        overrideUserInterfaceStyle = ReadingPaper.shownStyle
        view.backgroundColor = ReadingPaper.shownGround
        stage.view.backgroundColor = view.backgroundColor
        play.tintColor = ReadingPaper.shownInk
    }

    private func updatePlay() {
        let isPlaying = place.isPlaying
        layOutSides()
        play.configuration?.image = UIImage(systemName: isPlaying ? "pause.fill" : "play.fill",
                                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium))
        play.accessibilityLabel = NSLocalizedString(isPlaying ? "reader.text.pause" : "reader.text.play")
        play.isHidden = place.text?.sentences.isEmpty != false || end != nil
        spoken.isHidden = play.isHidden
        UIView.animate(withDuration: 0.25) { self.play.alpha = isPlaying ? 0.35 : 0.8 }
    }

    func abandonOpening() {
        generation += 1
        pause()
        opening?.cancel()
        setting?.cancel()
        preparation?.cancel()
        (opening, setting, preparation, setFor) = (nil, nil, nil, nil)
        pageList.stop()
    }

    func open(_ chapter: HonbakoKit.Chapter, at page: Int) {
        opening?.cancel()
        opening = Task { [weak self] in await self?.load(chapter, at: page) }
    }

    func load(_ chapter: HonbakoKit.Chapter, at page: Int) async {
        generation += 1
        let request = generation
        pause()
        preparation?.cancel()
        setting?.cancel()
        (preparation, setting) = (nil, nil)
        if pageList.chapter != chapter || pageList.pages.isEmpty {
            guard await pageList.open(chapter) else { return }
        }
        guard !Task.isCancelled, request == generation else { return }
        let pages = pageList.pages
        guard !pages.isEmpty, pages.allSatisfy(\.isWriting) else {
            clear()
            host?.take(.listed(pages))
            return
        }
        let height = page > 0 && page != .max ? await pageList.readingHeight(of: chapter) : nil
        guard !Task.isCancelled, request == generation else { return }
        loadViewIfNeeded()
        clear()
        (self.chapter, landing) = (chapter, page == .max ? 1 : height ?? 0)
        writing = pages.count == 1 ? pages[0].writing() ?? ""
            : pages.compactMap { $0.writing() }.map(ReaderTextContents.plain).joined(separator: "\n\n")
        view.layoutIfNeeded()
        await setText()?.value
    }

    private func clear() {
        hideEnd()
        (chapter, writing, setFor, hasFinished) = (nil, nil, nil, false)
        (place.text, place.words, place.sentence, place.word) = (nil, [], 0, 0)
        contents = []
    }

    @discardableResult
    private func setText(after delay: Duration = .zero) -> Task<Void, Never>? {
        guard let writing, room.width > 0, room.height > 0 else { return nil }
        let defaults = UserDefaults.standard
        var style = TypeStyle()
        style.face = defaults.string(forKey: ReaderTextFont.userDefaultsKey) ?? style.face
        style.size = CGFloat(defaults.double(forKey: "Reader.textFontSize")) * (room.width > 500 && room.height > 500 ? 1.7 : 1.35)
        style.leading = CGFloat(defaults.double(forKey: "Reader.textLineSpacing"))
        let request = Request(style: style, column: room.size, ink: ReadingPaper.shownInk, isBold: UIAccessibility.isBoldTextEnabled)
        guard request != setFor else { return setting }
        setFor = request
        setting?.cancel()
        let run = generation
        setting = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) {
                GuidedText.make(writing, style: request.style, ink: request.ink, column: request.column)
            }
            let made = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, run == generation else { return }
            show(made)
        }
        return setting
    }

    private func show(_ text: GuidedText) {
        let isNew = place.text == nil
        let character = isNew ? text.character(atHeight: landing) : characterInFocus
        place.leading = setFor?.style.leading ?? place.leading
        place.text = text
        contents = text.parts.map { .init(title: $0.title, page: page(at: text.sentences[$0.sentence].range.location) - 1) }
        go(toCharacter: character)
        if isNew, let first = pageList.pages.first {
            host?.take(.listed(Array(repeating: first, count: text.sentences.isEmpty ? 0 : text.pages)))
        }
        report()
        updatePlay()
    }

    private var characterInFocus: Int {
        guard let text = place.text, text.sentences.indices.contains(place.sentence) else { return 0 }
        guard place.unit == .word, place.words.indices.contains(place.word) else { return text.sentences[place.sentence].range.location }
        return place.words[place.word].location
    }

    private func go(toCharacter character: Int) {
        guard let text = place.text, !text.sentences.isEmpty else { return }
        read(text.sentence(at: character))
        guard place.unit == .word else { return }
        place.word = max(0, (place.words.firstIndex { $0.location > character } ?? place.words.count) - 1)
    }

    private func read(_ sentence: Int, fromItsEnd: Bool = false) {
        guard let text = place.text else { return }
        place.sentence = sentence
        place.words = place.unit == .word ? text.words(of: sentence) : []
        place.word = fromItsEnd ? max(0, place.words.count - 1) : 0
        spoken.accessibilityValue = text.letters.substring(with: text.sentences[sentence].range)
    }

    private func page(at character: Int) -> Int {
        guard let text = place.text else { return 1 }
        return Int((text.height(at: character) * Double(text.pages - 1)).rounded()) + 1
    }

    var pageInFocus: Int { page(at: characterInFocus) }
    var showsChapterEnd: Bool { false }
    var isStill: Bool { !place.isPlaying }
    var showsAd: Bool { end?.showsAd == true }

    private var isAtLastStep: Bool {
        guard let text = place.text else { return false }
        return place.sentence >= text.sentences.count - 1 && place.word >= place.words.count - 1
    }

    private func report() {
        guard let text = place.text, !text.sentences.isEmpty, end == nil else { return }
        let page = pageInFocus
        host?.take(.showing(page...page, height: text.height(at: characterInFocus)))
        if isAtLastStep { finish() }
    }

    private func finish() {
        guard !hasFinished, host?.isOpeningBook != true else { return }
        hasFinished = true
        host?.take(.finished)
    }

    func go(toPage page: Int) {
        guard let text = place.text else { return }
        pause()
        leaveEnd()
        go(toCharacter: text.character(atHeight: Double(page - 1) / Double(max(1, text.pages - 1))))
        report()
    }

    var currentContentsIndex: Int? { place.text?.parts.lastIndex { $0.sentence <= place.sentence } }

    func openContents(at index: Int) {
        guard let text = place.text, text.parts.indices.contains(index) else { return }
        pause()
        leaveEnd()
        read(text.parts[index].sentence)
        report()
    }

    @objc private func onTapped() { tapped(forward: true) }
    @objc private func backTapped() { tapped(forward: false) }

    private func tapped(forward: Bool) {
        if place.isPlaying { return pause() }
        host?.take(.dragged)
        step(forward: forward)
    }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        host?.take(.dragged)
        turn(left: swipe.direction == .right || swipe.direction == .down)
    }

    func turn(left: Bool) {
        step(forward: !left, bySentence: place.isPlaying)
        if place.isPlaying { playOn() }
    }

    private func step(forward: Bool, bySentence: Bool = false) {
        guard let text = place.text, !text.sentences.isEmpty else { return }
        if let end {
            if end.forward == forward { return enter(end) }
            leaveEnd()
            return report()
        }
        let animates = UserDefaults.standard.bool(forKey: "Reader.animatePageTransitions") && !UIAccessibility.isReduceMotionEnabled
        let withinSentence = place.unit == .word && !bySentence && place.words.indices.contains(place.word + (forward ? 1 : -1))
        let next = place.sentence + (forward ? 1 : -1)
        guard withinSentence || text.sentences.indices.contains(next) else { return showEnd(forward: forward) }
        let now = ContinuousClock.now, isInHaste = lastStep.map { now - $0 < .milliseconds(700) } ?? false
        lastStep = now
        if isInHaste { place.leaps += 1 }
        withAnimation(animates && place.unit == .sentence && !isInHaste ? .smooth(duration: 0.42) : nil) {
            if withinSentence { place.word += forward ? 1 : -1 } else { read(next, fromItsEnd: !forward && !bySentence) }
        }
        if !place.isPlaying || !withinSentence || isAtLastStep { report() }
    }

    func stopMoving() { pause() }

    private func togglePlaying() { if place.isPlaying { pause() } else { startPlaying() } }

    private func startPlaying() {
        guard end == nil, place.text?.sentences.isEmpty == false else { return }
        host?.take(.turning)
        withAnimation(.easeOut(duration: 0.25)) { place.isPlaying = true }
        updatePlay()
        playOn()
    }

    private func playOn() {
        playing?.cancel()
        UIApplication.shared.isIdleTimerDisabled = true
        playing = Task { [weak self] in
            var due = ContinuousClock.now
            while let seconds = self?.secondsHere {
                due = max(due.advanced(by: .seconds(seconds)), .now)
                try? await Task.sleep(until: due, clock: .continuous)
                guard let self, !Task.isCancelled else { return }
                step(forward: true)
                UIApplication.shared.isIdleTimerDisabled = true
                if end != nil { return pause() }
            }
        }
    }

    private var secondsHere: Double? {
        guard let text = place.text else { return nil }
        let pace = Double(max(1, UserDefaults.standard.integer(forKey: "Reader.textWordsPerMinute")))
        guard place.unit == .word, text.sentences[place.sentence].kind == .words, place.words.indices.contains(place.word)
        else { return text.seconds(forSentence: place.sentence, wordsPerMinute: pace) }
        return text.seconds(for: place.words[place.word], wordsPerMinute: pace)
    }

    private func pause() {
        guard place.isPlaying else { return }
        playing?.cancel()
        playing = nil
        UIApplication.shared.isIdleTimerDisabled = HonbakoWatchTurns.shared.keepsLit
        withAnimation(.easeOut(duration: 0.25)) { place.isPlaying = false }
        updatePlay()
        report()
    }

    private func showEnd(forward: Bool) {
        guard end == nil, let chapter else { return }
        if forward { finish() }
        let page = ChapterEnd(current: chapter, chapter: host?.neighbour(forward ? .next : .previous, of: chapter), forward: forward) { [weak self] end in
            self?.enter(end)
        }
        end = page
        addChild(page)
        page.view.frame = view.bounds
        if page.showsAd { view.addSubview(page.view) } else { view.insertSubview(page.view, belowSubview: back) }
        page.didMove(toParent: self)
        view.accessibilityElements = [page.view as Any, spoken]
        UIView.transition(with: view, duration: 0.25, options: .transitionCrossDissolve) {}
        updatePlay()
    }

    private func leaveEnd() {
        preparation?.cancel()
        preparation = nil
        hideEnd()
    }

    private func hideEnd() {
        guard let page = end else { return }
        end = nil
        page.willMove(toParent: nil)
        page.view.removeFromSuperview()
        page.removeFromParent()
        view.accessibilityElements = [spoken, play]
        updatePlay()
    }

    private func enter(_ end: ChapterEnd) {
        guard preparation == nil, let destination = end.chapter else { return }
        let request = generation, forward = end.forward
        preparation = Task { [weak self] in
            guard let self else { return }
            let pages = await pageList.prepare(destination)
            guard !Task.isCancelled, generation == request else { return }
            preparation = nil
            guard !pages.isEmpty else { return hideEnd() }
            host?.take(.entered(destination))
            if pages.allSatisfy(\.isWriting) {
                await load(destination, at: forward ? 0 : .max)
            } else {
                host?.take(.listed(pages))
            }
        }
    }
}

private final class SpokenSentence: UIView {
    var step: (Bool) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityIdentifier = "Honbako.Reader.Guided.Sentence"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func accessibilityIncrement() { step(true) }
    override func accessibilityDecrement() { step(false) }
}
