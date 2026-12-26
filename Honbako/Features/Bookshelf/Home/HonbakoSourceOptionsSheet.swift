import HonbakoKit
import SwiftUI

struct HonbakoSourceOptionsSheet: View {
    @ObservedObject var model: HonbakoSourceBrowseModel
    @Environment(\.dismiss) private var dismiss
    @State private var state: HonbakoSourceFilterState

    init(model: HonbakoSourceBrowseModel) {
        self.model = model
        _state = State(initialValue: HonbakoSourceFilterState(filters: model.otherFilters, applied: model.options.filters))
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        ForEach(state.filters) { row(for: $0) }
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoSheetPaper()
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset", systemImage: "arrow.counterclockwise") { state.reset() }
                        .disabled(state.changed.isEmpty)
                        .accessibilityIdentifier("Honbako.Source.Filters.Reset")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show Results", systemImage: "checkmark") { apply() }
                        .accessibilityIdentifier("Honbako.Source.Filters.Apply")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("Honbako.Source.Filters")
    }

    private func apply() {
        let values = state.changed
        dismiss()
        Task { await model.applyFilters(values) }
    }

    @ViewBuilder private func row(for filter: HonbakoKit.Filter) -> some View {
        switch (filter.kind, state.value(filter.id)) {
        case (.pickOne(let options), .select(_, let current)?):
            Picker(selection: Binding { current } set: { state.set(.select(id: filter.id, value: $0)) }) {
                ForEach(options) { Text(verbatim: $0.title) }
            } label: { Text(verbatim: filter.title) }
        case (.pickAny(let options, let canExclude), let value?):
            NavigationLink {
                HonbakoSourceOptionPicker(title: filter.title, options: options, canExclude: canExclude,
                                          value: Binding { state.value(filter.id) ?? value } set: { state.set($0) })
            } label: {
                LabeledContent {
                    if case .multiselect(_, let included, let excluded) = value {
                        Text(Self.summary(included: included.count, excluded: excluded.count))
                    }
                } label: { Text(verbatim: filter.title) }
            }
        case (.text(let placeholder), .text(_, let current)?):
            TextField(text: Binding { current } set: { state.set(.text(id: filter.id, value: $0)) }) {
                Text(verbatim: placeholder)
            }
        default:
            EmptyView()
        }
    }

    static func summary(included: Int, excluded: Int) -> String {
        switch (included, excluded) {
        case (0, 0): String(localized: "Any")
        case (_, 0): String(localized: "\(included) included")
        case (0, _): String(localized: "\(excluded) excluded")
        default: String(localized: "\(included) included, \(excluded) excluded")
        }
    }
}

private struct HonbakoSourceOptionPicker: View {
    let title: String
    let options: [HonbakoKit.Filter.Option]
    let canExclude: Bool
    @Binding var value: HonbakoKit.FilterValue

    var body: some View {
        List(options) { option in
            let (included, excluded) = state(option.id)
            Button {
                value = HonbakoSourceFilterState.cycle(option.id, in: value, canExclude: canExclude)
            } label: {
                HStack {
                    Text(verbatim: option.title).foregroundStyle(.primary)
                    Spacer()
                    if included {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                    } else if excluded {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                    }
                }
                .contentShape(.rect)
            }
            .accessibilityValue(included ? String(localized: "Included") : excluded ? String(localized: "Excluded") : "")
            .accessibilityAddTraits(included || excluded ? .isSelected : [])
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if canExclude {
                Text("Tap once to include, again to exclude.")
                    .font(.footnote)
                    .honbakoPaperInk()
                    .padding(.bottom, 8)
            }
        }
    }

    private func state(_ id: String) -> (Bool, Bool) {
        guard case .multiselect(_, let included, let excluded) = value else { return (false, false) }
        return (included.contains(id), excluded.contains(id))
    }
}
