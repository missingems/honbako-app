import HonbakoKit
import SwiftUI

struct SourceTitleRow: View {
    let source: HonbakoKit.Source

    private var details: String {
        if OwnServer(source: source.key) != nil, !SourceKey.isExtension(source.key) { return ServerAccount(key: source.key).host }
        let language = SourceLanguage.displayName(for: SourceLanguage.codeShown(for: source.languages))
        return "v\(source.version) · \(language)"
    }

    private var icon: some View { SourceBadge(source: source.key, picture: source.imageUrl, side: 48) }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(source.name).font(.headline)
            Text(details).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            icon
            words
            Spacer()
            if source.contentRating != .safe {
                let suggestive = source.contentRating == .containsNsfw
                Text(suggestive ? "17+" : "18+")
                    .font(.caption.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .foregroundStyle(suggestive ? Color.orange : Color.red)
                    .background((suggestive ? Color.orange : Color.red).opacity(0.14), in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }
}
