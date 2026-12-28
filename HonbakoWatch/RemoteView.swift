import SwiftUI

struct RemoteView: View {
    let remote: Remote
    @State private var width: CGFloat = 180
    @GestureState private var touch: CGPoint?

    private static let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Honbako"

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let wait = remote.wait { waiting(wait) } else if let place = remote.place {
                VStack(spacing: 6) {
                    pad(place)
                    HStack(spacing: 6) {
                        button("Turn Left", "chevron.left", .left, isNext: place.nextIsLeft)
                        button("Turn Right", "chevron.right", .right, isNext: !place.nextIsLeft)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 6)
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .onChange(of: touch == nil) { _, isOver in if isOver { remote.dropUnlessLifted() } }
    }

    private func pad(_ place: HonbakoWatchPlace) -> some View {
        RemotePad(page: place.page, pages: place.pages, touch: touch)
            .contentShape(Rectangle())
            .gesture(finger)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(place.page < 1 ? "Next Page" : "Next Page, page \(place.page) of \(place.pages)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { remote.turn(.next) }
    }

    private func button(_ name: LocalizedStringKey, _ symbol: String, _ kind: HonbakoWatchMessage.Kind, isNext: Bool) -> some View {
        Button { remote.turn(kind) } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(.white.opacity(0.2), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .handGestureShortcut(.primaryAction, isEnabled: isNext)
    }

    private func waiting(_ wait: HonbakoWatchWait) -> some View {
        VStack(spacing: 8) {
            Image(systemName: wait.symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(wait.words(app: Self.app))
                .font(.footnote)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
        }
        .padding()
        .accessibilityElement(children: .combine)
    }

    private var finger: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touch) { value, touch, _ in touch = value.location }
            .onChanged { remote.slide(to: $0.translation.width / max(1, width * 0.65), strays: abs($0.translation.height) > 14) }
            .onEnded { _ in remote.lift() }
    }
}

struct RemotePad: View {
    let page: Int, pages: Int
    var touch: CGPoint?

    var body: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(.white.opacity(touch == nil ? 0.12 : 0.17))
            .overlay {
                if let touch {
                    Circle()
                        .fill(RadialGradient(colors: [.white.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 44))
                        .frame(width: 88, height: 88)
                        .position(touch)
                }
            }
            .overlay {
                if page < 1 {
                    Image(systemName: "book")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        Text(page, format: .number)
                            .font(.system(.largeTitle, weight: .semibold).monospacedDigit())
                            .contentTransition(.numericText())
                        Text("of \(pages)", comment: "Under the page number")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .animation(.default, value: page)
                }
            }
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
    }
}
