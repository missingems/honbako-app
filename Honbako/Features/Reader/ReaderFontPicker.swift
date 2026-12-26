import SwiftUI

struct ReaderFontPicker: View {
    @AppStorage(ReaderTextFont.userDefaultsKey) private var selection = ReaderTextFont.serif
    private let values = ReaderTextFont.values()
    @ScaledMetric(relativeTo: .caption2) private var tileWidth: CGFloat = 84
    @ScaledMetric(relativeTo: .caption2) private var tileHeight: CGFloat = 72
    @ScaledMetric(relativeTo: .title) private var sampleSize: CGFloat = 26
    @ScaledMetric(relativeTo: .title) private var sampleHeight: CGFloat = 34

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(values, id: \.self) { value in
                        sample(value)
                            .id(value)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
        }
        .listRowInsets(EdgeInsets())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(NSLocalizedString("reader.text.font"))
        .accessibilityIdentifier("Honbako.Reader.Fonts")
    }

    private func sample(_ value: String) -> some View {
        let selected = selection == value
        return Button {
            guard selection != value else { return }
            selection = value
            NotificationCenter.default.post(name: .init(ReaderTextFont.userDefaultsKey), object: value)
        } label: {
            VStack(spacing: 6) {
                Text(verbatim: "Aa")
                    .font(ReaderTextFont.swiftUIFont(for: value, size: sampleSize))
                    .frame(height: sampleHeight)
                Text(ReaderTextFont.title(for: value))
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 4)
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
            }
            .frame(width: tileWidth, height: tileHeight)
            .background(.fill.quaternary, in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ReaderTextFont.title(for: value))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("Honbako.Reader.Font.\(value)")
    }
}
