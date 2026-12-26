import SwiftUI

struct HonbakoRepositoryRow: View {
    let name: String
    let link: String
    var server: String?
    var problem: String?
    let refresh: () async -> Void
    let remove: () -> Void
    @State private var isRefreshing = false
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).lineLimit(1)
                Text(Self.shortLink(link))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if let server {
                    Text(server).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                if let problem {
                    Text("Couldn’t read its list: \(problem)").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if isRefreshing {
                ProgressView()
            } else {
                Button(action: copy) {
                    Label("Copy Link", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                        .labelStyle(.iconOnly)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("Honbako.Repositories.Copy")
                .accessibilityHidden(true)
            }
            Menu { actions } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("Honbako.Repositories.More")
            .accessibilityHidden(true)
        }
        .contextMenu { actions }
        .accessibilityAction(named: "Copy Link", copy)
        .accessibilityAction(named: "Refresh", refreshNow)
        .accessibilityAction(named: "Remove", remove)
        .swipeActions {
            Button("Remove", role: .destructive, action: remove).tint(.red)
            Button("Copy Link", systemImage: "doc.on.doc", action: copy).honbakoTint()
        }
        .sensoryFeedback(.success, trigger: isCopied) { _, new in new }
        .accessibilityIdentifier("Honbako.Repositories.\(name)")
    }

    @ViewBuilder private var actions: some View {
        Button("Copy Link", systemImage: "doc.on.doc", action: copy)
        Button("Refresh", systemImage: "arrow.clockwise", action: refreshNow)
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive, action: remove)
    }

    static func shortLink(_ link: String) -> String {
        guard let components = URLComponents(string: link), let host = components.host else { return link }
        return host + components.path
    }

    private func refreshNow() {
        Task {
            isRefreshing = true
            await refresh()
            isRefreshing = false
        }
    }

    private func copy() {
        UIPasteboard.general.string = link
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }
}
