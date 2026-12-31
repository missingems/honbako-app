import SwiftUI

struct RemoteView: View {
    let remote: Remote

    var body: some View {
        if remote.device == nil { DeviceList(remote: remote) } else { PadView(remote: remote) }
    }
}

struct DeviceList: View {
    let remote: Remote

    var body: some View {
        NavigationStack {
            List {
                ForEach(remote.devices) { device in
                    Button { remote.choose(device) } label: {
                        Label { Marquee(device.name) } icon: { Image(systemName: device.symbol) }
                    }
                }
                if !remote.searches {
                    Button { remote.search() } label: { Label("Find Other Devices", systemImage: "magnifyingglass") }
                } else if remote.mayNotSearch {
                    Text("To find other devices, open \(Remote.app) on your iPhone and allow Local Network.")
                        .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                } else if remote.devices.count == 1 {
                    HStack(spacing: 8) {
                        ProgressView().frame(width: 20, height: 20)
                        Text("Looking on your Wi-Fi")
                    }
                    .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
            }
            .navigationTitle(Remote.app)
        }
    }
}

struct PadView: View {
    let remote: Remote
    @State private var stop = 0
    @State private var place = 0.0
    @State private var mayLeave = true
    @State private var size = CGSize(width: 200, height: 240)
    @State private var turn: DotPad.Turn?
    @State private var choosesSource = false
    @State private var trouble: RemoteNotice?
    @GestureState private var touch: CGPoint?
    @FocusState private var hasCrown: Bool

    private var last: Int { max(1, remote.shelf.total ?? 1) }

    var body: some View {
        ZStack {
            Color.black
            if place < 1 { pad.offset(y: -max(0, place) * size.height).opacity(1 - max(0, place)) }
            if place > 0 { library }
        }
        .overlay(alignment: .topLeading) { if place >= 0.5, remote.shelf.sources.count > 1 || remote.shelf.source != nil { sourceButton } }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .ignoresSafeArea()
        .focusable()
        .focused($hasCrown)
        .digitalCrownRotation(detent: $stop, from: mayLeave ? -1 : 0, through: last, by: 1, sensitivity: .low, isContinuous: false,
                              isHapticFeedbackEnabled: true) { place = $0.offset } onIdle: {
            mayLeave = stop <= 0
            withAnimation(.snappy(duration: 0.25)) { place = Double(stop) }
        }
        .onAppear { hasCrown = true }
        .onChange(of: stop) { moved() }
        .onChange(of: touch == nil) { _, isOver in if isOver { remote.dropUnlessLifted() } }
        .sheet(isPresented: $choosesSource) { SourceList(remote: remote) { stand(at: 1) } }
        .alert(trouble?.words ?? "", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } })) { Button("OK") {} }
    }

    private func moved() {
        if stop < 0 { return remote.leave() }
        withAnimation(.snappy(duration: 0.25)) { place = Double(stop) }
        if stop > 0 {
            mayLeave = false
            remote.shelf.look(around: stop - 1)
        }
    }

    private func stand(at stop: Int) {
        self.stop = stop
        withAnimation(.snappy(duration: 0.3)) { place = Double(stop) }
        hasCrown = true
    }

    private var pad: some View {
        ZStack {
            Button { press(isLeft: remote.place?.nextIsLeft ?? false) } label: { Color.black }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction, isEnabled: remote.notice == nil && stop == 0)
                .accessibilityHidden(true)
            DotPad(page: page, pages: remote.place?.pages ?? 0, isWrittenOn: page > 0 || remote.notice != nil, touch: touch, turn: turn)
            if let notice = remote.notice { NoticeView(notice: notice) } else if page > 0 { PageNumber(page: page) }
        }
        .contentShape(Rectangle())
        .gesture(finger, isEnabled: remote.notice == nil)
        .simultaneousGesture(flick)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press(isLeft: remote.place?.nextIsLeft ?? false) }
        .accessibilityAction(named: "Turn Left") { press(isLeft: true) }
        .accessibilityAction(named: "Turn Right") { press(isLeft: false) }
        .accessibilityAction(named: "Library") { stand(at: 1) }
        .accessibilityAction(named: "Devices") { remote.leave() }
        .task(id: turn) {
            guard turn != nil else { return }
            try? await Task.sleep(for: .seconds(DotPad.Turn.lasts))
            if !Task.isCancelled { turn = nil }
        }
    }

    private var page: Int { remote.notice == nil ? remote.place?.page ?? 0 : 0 }

    private var spoken: Text {
        if let notice = remote.notice { return Text(notice.words) }
        guard let place = remote.place, place.page > 0 else { return Text("Next Page") }
        return Text("Next Page, page \(place.page) of \(place.pages)")
    }

    private func press(isLeft: Bool) {
        guard remote.notice == nil else { return }
        remote.turn(isLeft ? .left : .right)
        turn = .init(isLeft: isLeft, at: CGPoint(x: isLeft ? 0 : size.width, y: size.height / 2))
    }

    private var finger: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touch) { value, touch, _ in touch = value.location }
            .onChanged { remote.slide(to: $0.translation.width / max(1, size.width * 0.65), strays: abs($0.translation.height) > 14) }
            .onEnded { value in
                if let isLeft = remote.lift(onLeft: value.startLocation.x < size.width / 2) { turn = .init(isLeft: isLeft, at: value.location) }
            }
    }

    @ViewBuilder private var library: some View {
        let shelf = remote.shelf
        if let total = shelf.total, total > 0 {
            let first = max(1, Int(place.rounded(.down))), end = min(total, first + 1)
            ForEach(Array(first...max(first, end)), id: \.self) { index in
                BookCard(book: shelf.book(index - 1), cover: shelf.book(index - 1).flatMap { shelf.covers[$0.id] })
                    .offset(y: (Double(index) - place) * size.height)
                    .onTapGesture { open(index) }
            }
            .gesture(flick)
        } else {
            NoticeView(notice: shelf.total == 0 ? .init(symbol: "books.vertical", words: String(localized: "No books yet"))
                       : shelf.isUnknown ? .init(symbol: "iphone", words: String(localized: "The library didn’t come. Update \(Remote.app) on your iPhone if this stays."))
                       : .init(symbol: "books.vertical", words: String(localized: "Fetching the library")))
                .offset(y: max(0, 1 - place) * size.height)
        }
    }

    private var flick: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.height) > max(40, abs(value.translation.width) * 1.5) else { return }
            let next = stop + (value.translation.height < 0 ? 1 : -1)
            if next < 0 { remote.leave() } else { stand(at: min(last, next)) }
        }
    }

    private var sourceButton: some View {
        Button { choosesSource = true } label: {
            Text(remote.shelf.source?.name ?? String(localized: "All"))
                .font(.caption.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 28)
                .background(.white.opacity(0.2), in: .capsule)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: size.width * 0.5, alignment: .leading)
        .padding(.leading, 18).padding(.top, 12)
        .accessibilityLabel(Text("Source: \(remote.shelf.source?.name ?? String(localized: "All"))"))
    }

    private func open(_ index: Int) {
        guard let book = remote.shelf.book(index - 1) else { return }
        stand(at: 0)
        Task {
            trouble = await remote.open(book)
            if trouble != nil { stand(at: index) }
        }
    }
}

struct BookCard: View {
    let book: HonbakoRemoteBook?
    let cover: UIImage?

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFit()
                } else {
                    RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.12)).aspectRatio(2 / 3, contentMode: .fit)
                        .overlay { Image(systemName: "book.closed").foregroundStyle(.secondary) }
                }
            }
            .clipShape(.rect(cornerRadius: 5))
            .frame(maxHeight: .infinity)
            Marquee(book?.title ?? " ", alignment: .center).font(.footnote.weight(.semibold))
            Text(book?.detail ?? " ").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.top, 46).padding(.bottom, 16).padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(book?.title ?? ""))
        .accessibilityAddTraits(.isButton)
    }
}

struct SourceList: View {
    let remote: Remote
    let chosen: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            row(nil, String(localized: "All"))
            ForEach(remote.shelf.sources) { row($0, $0.name) }
        }
    }

    private func row(_ source: HonbakoRemoteSource?, _ name: String) -> some View {
        Button {
            remote.shelf.show(source)
            dismiss()
            chosen()
        } label: {
            HStack {
                Marquee(name)
                if remote.shelf.source == source { Image(systemName: "checkmark").foregroundStyle(.secondary) }
            }
        }
    }
}

struct NoticeView: View {
    let notice: RemoteNotice

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: notice.symbol).font(.title2).foregroundStyle(.secondary)
            Text(notice.words).font(.footnote).multilineTextAlignment(.center).minimumScaleFactor(0.7)
        }
        .padding(24)
        .accessibilityElement(children: .combine)
    }
}
