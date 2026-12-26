import SwiftUI

enum HonbakoImportPlace: String, Identifiable, CaseIterable {
    case files, server, extensions

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .files: "Files"
        case .server: "Personal Server"
        case .extensions: "Extensions"
        }
    }

    var symbol: String {
        switch self {
        case .files: "folder"
        case .server: "externaldrive"
        case .extensions: "puzzlepiece.extension"
        }
    }

    @MainActor static var offered: [Self] {
        #if HONBAKO_EXTERNAL_SOURCES
        if HonbakoExtensionsHelp.Runtime.current == .device { return allCases }
        #endif
        return [.files, .server]
    }
}

struct HonbakoImportMenu: View {
    var isInBar = false
    var isBusy = false
    let choose: (HonbakoImportPlace) -> Void

    var body: some View {
        if isInBar { menu } else { menu.honbakoPageButton() }
    }

    private var menu: some View {
        Menu {
            ForEach(HonbakoImportPlace.offered) { place in
                Button(place.title, systemImage: place.symbol) { choose(place) }
                    .accessibilityIdentifier("Honbako.Import.\(place.rawValue)")
            }
        } label: {
            if isBusy {
                ProgressView().accessibilityLabel("Loading")
            } else if isInBar {
                Label("Import", systemImage: "square.and.arrow.down")
            } else {
                Text("Import")
            }
        }
        .disabled(isBusy)
        .accessibilityIdentifier("Honbako.Import")
    }
}

private struct HonbakoImporting: ViewModifier {
    @Binding var place: HonbakoImportPlace?
    @Binding var isPreparing: Bool
    @Binding var isOpen: Bool
    let didFinish: () -> Void
    @State private var picksFile = false

    private var sheet: Binding<HonbakoImportPlace?> {
        Binding { place == .files ? nil : place } set: { place = $0 }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: place) { if place == .files { place = nil; picksFile = true } }
            .sheet(item: sheet, onDismiss: didFinish) { place in
                NavigationStack {
                    Group {
                        #if HONBAKO_EXTERNAL_SOURCES
                        if place == .extensions { HonbakoExtensionsView() } else { HonbakoPersonalServerView() }
                        #else
                        HonbakoPersonalServerView()
                        #endif
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton { self.place = nil } } }
                }
                .honbakoTint()
            }
            .honbakoFileImport(isRequested: $picksFile, isPreparing: $isPreparing, isOpen: $isOpen)
    }
}

private struct HonbakoFileImport: ViewModifier {
    @Binding var isRequested: Bool
    @Binding var isPreparing: Bool
    @Binding var isOpen: Bool
    @State private var picks = false
    @State private var pickedURL: URL?
    @State private var file: PickedFile?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .task(id: isUnderWay) {
                if !isUnderWay { try? await Task.sleep(for: .milliseconds(600)) }
                if !Task.isCancelled, isOpen != isUnderWay { isOpen = isUnderWay }
            }
            .onChange(of: isRequested) { if isRequested { isRequested = false; start() } }
            .sheet(isPresented: $picks, onDismiss: inspect) {
                FileChooser(kinds: LocalFileImportView.contentTypes) { chosen in
                    pickedURL = chosen
                    if picks { picks = false } else { inspect() }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $file) { LocalFileImportView(file: $0) }
            .alert("import.failed.title", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("general.ok", role: .cancel) {}
            } message: { Text(failure ?? "") }
    }

    private var isUnderWay: Bool { isPreparing || picks || pickedURL != nil || file != nil || failure != nil }

    private func start() {
        guard !isPreparing else { return }
        isPreparing = true
        Task { @MainActor in
            defer { isPreparing = false }
            let installed = await SourceList.shared.entries()
            if !installed.contains(where: { $0.key == FilesSource.key }) {
                guard await SourceList.shared.add(.files) != nil else {
                    failure = String(localized: "Couldn’t prepare file import. Try again.")
                    return
                }
            }
            picks = true
        }
    }

    private func inspect() {
        guard let url = pickedURL else { return }
        pickedURL = nil
        isPreparing = true
        Task { @MainActor in
            defer { isPreparing = false }
            guard let info = await PickedFile.look(at: url) else {
                failure = NSLocalizedString("import.failed.message")
                return
            }
            file = info
        }
    }
}

extension View {
    func honbakoImporting(from place: Binding<HonbakoImportPlace?>, isPreparing: Binding<Bool>, isOpen: Binding<Bool>,
                          didFinish: @escaping () -> Void) -> some View {
        modifier(HonbakoImporting(place: place, isPreparing: isPreparing, isOpen: isOpen, didFinish: didFinish))
    }

    func honbakoFileImport(isRequested: Binding<Bool>, isPreparing: Binding<Bool>, isOpen: Binding<Bool> = .constant(false)) -> some View {
        modifier(HonbakoFileImport(isRequested: isRequested, isPreparing: isPreparing, isOpen: isOpen))
    }
}
