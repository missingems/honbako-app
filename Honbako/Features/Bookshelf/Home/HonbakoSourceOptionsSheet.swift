import HonbakoKit
import SwiftUI

struct HonbakoSourceOptionsSheet: View {
    @ObservedObject var model: HonbakoSourceBrowseModel
    @Environment(\.dismiss) private var dismiss
    @State private var state: HonbakoSourceFilterState
    @State private var order: HonbakoSourceBrowseModel.Order
    @State private var ascending: Bool

    init(model: HonbakoSourceBrowseModel) {
        self.model = model
        _state = State(initialValue: HonbakoSourceFilterState(filters: model.otherFilters, applied: model.options.filters))
        _order = State(initialValue: model.order)
        _ascending = State(initialValue: Self.ascending(model.order, in: model))
    }

    private static func ascending(_ order: HonbakoSourceBrowseModel.Order, in model: HonbakoSourceBrowseModel) -> Bool {
        if case .sort(let id, _) = order { model.isAscending(id) } else { false }
    }

    private var startAscending: Bool {
        if case .sort(let id, _) = model.startOrder { model.startsAscending(id) } else { false }
    }
    private var isUntouched: Bool {
        state.changed.isEmpty && order == model.startOrder && (!isSort || ascending == startAscending)
    }

    private var isListing: Bool { if case .listing = order { true } else { false } }
    private var isSort: Bool { if case .sort = order { true } else { false } }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if model.offersSort {
                        Section {
                            Picker("Sort By", selection: $order) {
                                ForEach(model.orders, id: \.order) { Text(verbatim: $0.title) }
                            }
                            .accessibilityIdentifier("Honbako.Source.Sort")
                            if isSort {
                                Picker("Order", selection: $ascending) {
                                    Text("Ascending").tag(true)
                                    Text("Descending").tag(false)
                                }
                            }
                        }
                    }
                    if !state.filters.isEmpty {
                        Section {
                            ForEach(state.filters) { row(for: $0) }
                        }
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoSheetPaper()
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset", systemImage: "arrow.counterclockwise") { reset() }
                        .disabled(isUntouched)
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
        .onChange(of: order) { if isListing { state.reset() } }
        .onChange(of: state.changed) { _, changed in if !changed.isEmpty, isListing { order = model.startOrder } }
        .onChange(of: model.otherFilters.map(\.id)) {
            state = HonbakoSourceFilterState(filters: model.otherFilters, applied: state.changed + model.options.filters)
            if order == .all { order = model.order }
        }
    }

    private func reset() {
        state.reset()
        order = model.startOrder
        ascending = startAscending
    }

    private func apply() {
        let (order, ascending, values) = (order, ascending, state.changed)
        dismiss()
        Task { await model.show(order, ascending: ascending, filters: values) }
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
