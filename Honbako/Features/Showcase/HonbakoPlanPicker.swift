import SwiftUI

struct HonbakoPlanPicker: View {
    let state: HonbakoPlanBarState
    let isDisabled: Bool
    let choose: (HonbakoSubscriptionPlan) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale

    static let stackedFrom = DynamicTypeSize.xxLarge
    private var stacked: Bool { typeSize >= Self.stackedFrom }

    var body: some View {
        Group {
            if stacked {
                VStack(spacing: 8) { choices }
            } else {
                HStack(spacing: 8) { choices }
            }
        }
        .padding(.top, stacked ? 0 : 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Plan"))
        .accessibilityIdentifier("Honbako.Plan.Picker")
    }

    private var choices: some View {
        ForEach(state.offers) { offer in
            let isSelected = offer.plan == state.selected
            Button { choose(offer.plan) } label: {
                Group {
                    if stacked { row(offer, isSelected: isSelected) } else { tile(offer) }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { HonbakoPaperBackground(surface: .card) }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isSelected ? AnyShapeStyle(HonbakoPalette.accent) : AnyShapeStyle(.primary.opacity(0.12)),
                                      lineWidth: isSelected ? 2 : 1 / displayScale)
                }
                .overlay(alignment: .top) { savingBadge(for: offer) }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isDisabled)
            .accessibilityLabel(state.accessibilityLabel(for: offer))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("Honbako.Plan.\(offer.plan.rawValue)")
        }
    }

    private func tile(_ offer: HonbakoPlanOffer) -> some View {
        VStack(spacing: 2) {
            Text(HonbakoPlanBarState.name(of: offer.plan))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(offer.displayPrice)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(period(of: offer.plan))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 6)
        .padding(.top, 20)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func savingBadge(for offer: HonbakoPlanOffer) -> some View {
        if !stacked, let saving = saving(for: offer) {
            Text(saving)
                .font(.caption2.weight(.bold))
                .foregroundStyle(HonbakoPalette.onAction)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(HonbakoPalette.action, in: Capsule())
                .alignmentGuide(.top) { $0[VerticalAlignment.center] }
        }
    }

    private func row(_ offer: HonbakoPlanOffer, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(HonbakoPlanBarState.name(of: offer.plan))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(state.priceLine(for: offer))
                    .font(.headline)
                    .foregroundStyle(.primary)
                if let saving = saving(for: offer) {
                    Text(saving).font(.caption.weight(.semibold)).foregroundStyle(HonbakoPalette.accent)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.body)
                .foregroundStyle(isSelected ? HonbakoPalette.accent : Color.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func period(of plan: HonbakoSubscriptionPlan) -> String {
        switch plan {
        case .monthly: String(localized: "per month")
        case .annual: String(localized: "per year")
        case .lifetime: String(localized: "once")
        }
    }

    private func saving(for offer: HonbakoPlanOffer) -> String? {
        guard offer.plan == .annual, let saving = state.yearlySaving else { return nil }
        return String(localized: "Save \(saving)%")
    }
}
