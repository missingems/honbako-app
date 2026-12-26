import SwiftUI

private struct HonbakoContinueReadingKey: EnvironmentKey {
    static let defaultValue: ((HonbakoBook, HonbakoBookTransitionSource?) -> Void)? = nil
}

extension EnvironmentValues {
    var honbakoContinueReading: ((HonbakoBook, HonbakoBookTransitionSource?) -> Void)? {
        get { self[HonbakoContinueReadingKey.self] }
        set { self[HonbakoContinueReadingKey.self] = newValue }
    }
}

struct HonbakoGridCoverTile<Actions: View>: View {
    let book: HonbakoBook
    let anchor: HonbakoBookSourceAnchor
    let openBook: (HonbakoBook, HonbakoBookTransitionSource?) -> Void
    var hasActions = false
    @ViewBuilder let actions: Actions
    @Environment(\.honbakoContinueReading) private var continueReading

    private var accessibilitySummary: String {
        var details = [book.opensVolumes ? String(localized: "\(book.volumeCount) volumes") : nil,
                       book.chapterLabel, book.pageLabel].compactMap { $0 }
        if let unread = book.unreadBadgeCount {
            details.append(String(localized: "\(unread) unread chapters"))
        }
        if book.finishedReadingAt != nil { details.append(String(localized: "Finished")) }
        return details.joined(separator: ", ")
    }

    var body: some View {
        let opensVolumes = book.opensVolumes
        Button {
            openBook(book, captureSource())
        } label: {
            HonbakoGridBookRepresentable(book: book, anchor: anchor)
                .aspectRatio(CGFloat(HonbakoGridBookPose.coverAspect), contentMode: .fit)
                .modifier(HonbakoShelfBook(book: book))
                .overlay(alignment: .bottomLeading) {
                    if opensVolumes { HonbakoVolumeCountBadge(count: book.volumeCount) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let unread = book.unreadBadgeCount { HonbakoUnreadCountBadge(count: unread) }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(HonbakoTilePointer())
        .modifier(HonbakoSeriesMenu(isSeries: opensVolumes && continueReading != nil,
            continueReading: { continueReading?(book, captureSource()) },
            showVolumes: { openBook(book, captureSource()) }, hasActions: hasActions, actions: actions))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(book.title)
        .accessibilityValue(accessibilitySummary)
        .accessibilityHint(opensVolumes ? Text("Show volumes") : Text("Open manga"))
        .accessibilityIdentifier("Honbako.Grid.Book.\(book.presentationID)")
    }

    private func captureSource() -> HonbakoBookTransitionSource? {
        anchor.view.flatMap { HonbakoBookTransitionSource.capture($0, replacementView: { anchor.view }) }
    }
}

private struct HonbakoTilePointer: ViewModifier {
    private static let exists = UIDevice.current.userInterfaceIdiom != .phone

    func body(content: Content) -> some View {
        if Self.exists { content.hoverEffect(.highlight) } else { content }
    }
}

private struct HonbakoSeriesMenu<Actions: View>: ViewModifier {
    let isSeries: Bool
    let continueReading: () -> Void
    let showVolumes: () -> Void
    let hasActions: Bool
    let actions: Actions

    func body(content: Content) -> some View {
        if isSeries || hasActions {
            content.contextMenu {
                if isSeries {
                    Button("Continue Reading", systemImage: "book", action: continueReading)
                    Button("Show Volumes", systemImage: "square.grid.2x2", action: showVolumes)
                }
                if hasActions {
                    if isSeries { Divider() }
                    actions
                }
            }
        } else {
            content
        }
    }
}

struct HonbakoUnreadCountBadge: View {
    let count: Int
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private static let tint = UIColor(red: 0.68, green: 0.13, blue: 0.21, alpha: 1)
    private static let glassTint = tint.withAlphaComponent(0.8)

    var body: some View {
        let label = Text(count, format: .number)
            .font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 4)
            .foregroundStyle(.white)
        Group {
            if reduceTransparency {
                label.background(Color(uiColor: Self.tint), in: .capsule)
            } else {
                label.background { HonbakoTileGlass(tint: Self.glassTint) }
            }
        }
        .padding(5)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct HonbakoVolumeCountBadge: View {
    let count: Int

    var body: some View {
        Label {
            Text(count, format: .number)
        } icon: {
            Image(systemName: "square.stack.fill")
        }
        .labelStyle(.titleAndIcon)
        .font(.caption.bold())
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(.regularMaterial, in: .capsule)
        .padding(5)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
