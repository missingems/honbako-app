import HonbakoKit
import NukeUI
import SwiftUI

struct HonbakoServerPageView: View {
    let server: String
    @Environment(\.honbakoShelfAccess) private var shelf
    @Environment(\.dismiss) private var dismiss
    @State private var source: HonbakoKit.Source?
    @State private var name = ""
    @State private var host = ""
    @State private var isOff = false
    @State private var asksToRemove = false
    @StateObject private var states = HonbakoServerStates()

    private var state: HonbakoServerState { states[server] }

    static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month().day().hour().minute())
    }

    var body: some View {
        List {
            Section { header }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            Group {
                if isOff {
                    Section { Button("Turn On") { Task { await SourceList.shared.turn(server, on: true); await look() } } }
                } else {
                    if let shelf {
                        HonbakoServerBooksSection(server: server, name: name, shelf: shelf)
                    }
                    ServerSyncSection(server: server)
                }
                Section {
                    if let source {
                        NavigationLink("Server Settings") { SourceSettingsView(source: source, isPushed: true) }
                            .accessibilityIdentifier("Honbako.Server.Settings")
                    }
                    Button("Remove Server", role: .destructive) { asksToRemove = true }
                        .accessibilityIdentifier("Honbako.Server.Remove")
                    .confirmationDialog("Remove \(name)?", isPresented: $asksToRemove, titleVisibility: .visible) {
                        Button("Remove Server", role: .destructive) {
                            Task {
                                await SourceList.shared.remove(server)
                                dismiss()
                            }
                        }
                    } message: { Text("Its books stay in your library. To read them, connect the server again.") }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .honbakoPageTitle(Text(verbatim: ""))
        .refreshable { await states.ask([server]) }
        .task {
            await look()
            if state == .connected, OwnServer.sharesPlaces(server) { await ServerSyncStatus.shared.sync(server) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in Task { await look() } }
    }

    private var header: some View {
        VStack(spacing: 10) {
            SourceBadge(source: server, picture: nil, side: 72).accessibilityHidden(true)
            VStack(spacing: 3) {
                Text(verbatim: name).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(verbatim: host).font(.subheadline).honbakoPaperInk().textSelection(.enabled)
            }
            .multilineTextAlignment(.center)
            if !isOff { status }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 6) {
            switch state {
            case .checking: ProgressView().controlSize(.mini)
            case .connected: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .silent, .signedOut: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            Text(state.title)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Honbako.Server.State")
        switch state {
        case .checking, .connected: EmptyView()
        case .silent:
            Text("Check that your Personal Server is on and its address is right.")
                .font(.footnote).honbakoPaperInk().multilineTextAlignment(.center)
        case .signedOut:
            Text("Sign in again in Server Settings.")
                .font(.footnote).honbakoPaperInk().multilineTextAlignment(.center)
        }
    }

    private func look() async {
        guard let entry = await SourceList.shared.entries(withExtensions: false).first(where: { $0.key == server }) else { return }
        (name, host, isOff) = (entry.name, ServerAccount(key: server).host, entry.isOff)
        source = await SavedSource.find(server)?.open()
        if !isOff { await states.ask([server]) }
    }
}

struct HonbakoServerBooksSection: View {
    let server: String
    let name: String
    let shelf: HonbakoShelfAccess
    @StateObject private var contents: HonbakoShelfContents

    init(server: String, name: String, shelf: HonbakoShelfAccess) {
        (self.server, self.name, self.shelf) = (server, name, shelf)
        _contents = StateObject(wrappedValue: HonbakoShelfContents(shelf.store))
    }

    var body: some View {
        let books = Self.reading(contents.library, on: server)
        Section {
            ForEach(books) { book in
                Button { shelf.open(book) } label: { HonbakoServerBookRow(book: book) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("Honbako.Server.Book.\(book.id.mangaKey)")
            }
            Button { shelf.browse(server) } label: {
                HStack {
                    Text("Browse \(name)")
                    Spacer()
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("Honbako.Server.Browse")
        } header: {
            if !books.isEmpty { Text("Continue Reading") }
        }
    }

    static func reading(_ library: [HonbakoBook], on server: String, limit: Int = 4) -> [HonbakoBook] {
        library.filter { OwnServer.key(of: $0.sourceKey) == server && $0.lastRead != nil && $0.finishedReadingAt == nil }
            .sorted { ($0.lastRead ?? .distantPast) > ($1.lastRead ?? .distantPast) }
            .prefix(limit).map(\.self)
    }
}

private struct HonbakoServerBookRow: View {
    let book: HonbakoBook
    @State private var request: ImageRequest?

    private var place: String {
        [book.chapterLabel, book.pageLabel].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 14) {
            LazyImage(request: request) { state in
                if let image = state.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.primary.opacity(0.08)
                }
            }
            .pipeline(request.map(HonbakoCoverArtworkLoader.shared.pipeline(for:)) ?? .shared)
            .frame(width: 44, height: 64)
            .clipShape(.rect(cornerRadius: 4))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: book.title).lineLimit(2)
                if !place.isEmpty { Text(verbatim: place).font(.subheadline).honbakoPaperInk().lineLimit(1) }
                if let share = book.readShare {
                    ProgressView(value: share).tint(HonbakoPalette.accent).padding(.top, 2)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: book.id) { request = await HonbakoCoverArtworkLoader.shared.coverRequest(for: book) }
    }
}
