import HonbakoKit
import SwiftUI

struct SettingSectionView: View {
    let section: SettingSection
    var source: HonbakoKit.Source?

    var body: some View {
        Section {
            ForEach(section.rows, id: \.key) { SettingRow(setting: $0, source: source) }
        } header: {
            if !section.title.isEmpty { Text(NSLocalizedString(section.title)).honbakoPaperInk() }
        } footer: {
            if let note = section.note { Text(NSLocalizedString(note)).honbakoPaperInk() }
        }
    }
}

struct SettingRow: View {
    let setting: Setting
    var source: HonbakoKit.Source?

    var body: some View {
        SettingControl(setting: setting, source: source)
            .id([source?.key, setting.key, setting.needs, setting.unless])
    }
}

private struct SettingControl: View {
    let setting: Setting
    @StateObject private var model: SettingModel

    init(setting: Setting, source: HonbakoKit.Source?) {
        self.setting = setting
        _model = StateObject(wrappedValue: SettingModel(setting: setting, source: source))
    }

    private var title: String { NSLocalizedString(setting.title) }

    var body: some View {
        control.disabled(!model.isUsable)
    }

    @ViewBuilder private var control: some View {
        switch setting.control {
        case .toggle(let note):
            Toggle(isOn: model.value(or: false)) {
                Text(title)
                if let note { Text(NSLocalizedString(note)).honbakoPaperInk() }
            }
        case .number(let range, let step):
            let number = model.value(or: range.lowerBound)
            Stepper(value: number, in: range, step: step) {
                LabeledContent(title) { Text(number.wrappedValue, format: .number).honbakoPaperInk() }
            }
        case .choice(let choices, let initial):
            let chosen = model.value(or: initial ?? "")
            if choices.count <= 8 {
                Picker(title, selection: chosen) {
                    ForEach(choices, id: \.value) { Text(NSLocalizedString($0.title)).tag($0.value) }
                }
                .pickerStyle(.menu)
            } else {
                NavigationLink {
                    SettingChoices(title: title, choices: choices, chosen: chosen)
                } label: {
                    LabeledContent(title) {
                        if let choice = choices.first(where: { $0.value == chosen.wrappedValue }) {
                            Text(NSLocalizedString(choice.title)).honbakoPaperInk()
                        }
                    }
                }
            }
        case .text(let field, let initial):
            SettingTextField(title: title, field: field, saved: model.value(or: initial ?? ""))
        case .lines(let placeholder):
            SettingLines(title: title, placeholder: NSLocalizedString(placeholder), lines: model.value(or: []))
        case .signIn(.password(let byEmail)):
            PasswordSignInRow(title: title, byEmail: byEmail, model: model)
        case .signIn(.page(let url)):
            PageSignInRow(title: title, url: url, model: model)
        }
    }
}

private struct SettingChoices: View {
    let title: String
    let choices: [Setting.Choice]
    @Binding var chosen: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(choices, id: \.value) { choice in
            let isChosen = choice.value == chosen
            Button {
                chosen = choice.value
                dismiss()
            } label: {
                LabeledContent {
                    Image(systemName: "checkmark").opacity(isChosen ? 1 : 0).accessibilityHidden(true)
                } label: {
                    Text(NSLocalizedString(choice.title))
                }
            }
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingTextField: View {
    let title: String
    let field: Setting.TextField
    @Binding var saved: String
    @State private var typed: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        TextField(title, text: Binding { typed ?? saved } set: { typed = $0 },
                  prompt: Text(NSLocalizedString(field.placeholder)))
            .focused($isTyping)
            .submitLabel(.done)
            .autocorrectionDisabled()
            .keyboardType(field.kind == .webAddress ? .URL : .default)
            .textInputAutocapitalization(field.kind == .name ? nil : .never)
            .onChange(of: isTyping) { if !isTyping { save() } }
            .onDisappear(perform: save)
    }

    private func save() {
        if let typed, typed != saved { saved = typed }
        typed = nil
    }
}

private struct SettingLines: View {
    let title: String
    let placeholder: String
    @Binding var lines: [String]
    @State private var isAdding = false
    @State private var newLine = ""

    var body: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element).lineLimit(1) }
            .onDelete { lines.remove(atOffsets: $0) }
            .onMove { lines.move(fromOffsets: $0, toOffset: $1) }
        Button(NSLocalizedString("general.add"), systemImage: "plus") { isAdding = true }
            .alert(title, isPresented: $isAdding) {
                TextField(placeholder, text: $newLine).autocorrectionDisabled()
                Button(NSLocalizedString("general.cancel"), role: .cancel) { newLine = "" }
                Button(NSLocalizedString("general.add")) {
                    let line = newLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !line.isEmpty { lines.append(line) }
                    newLine = ""
                }
            }
    }
}
