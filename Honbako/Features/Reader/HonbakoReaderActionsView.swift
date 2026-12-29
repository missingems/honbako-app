import HonbakoKit
import SwiftUI

struct HonbakoReaderActionsView: View {
    @StateObject private var model: HonbakoReaderActionsModel
    @ObservedObject private var pro = HonbakoProStore.shared
    @ObservedObject var chapterState: HonbakoReaderChapterState
    @State private var removingDownloads = false
    @State private var removing: HonbakoRemovalLoss?
    @State private var repairing = false
    @State private var hearsOfChapters = false
    @State private var savesNewChapters = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let sourceAvailable: Bool
    let requestPro: (HonbakoProFeature) -> Void
    let discard: () -> Void

    init(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter,
         chapters: [HonbakoKit.Chapter], sourceAvailable: Bool,
         chapterState: HonbakoReaderChapterState, requestPro: @escaping (HonbakoProFeature) -> Void,
         discard: @escaping () -> Void = {}) {
        _model = StateObject(wrappedValue: HonbakoReaderActionsModel(manga: manga, chapter: chapter, chapters: chapters))
        self.sourceAvailable = sourceAvailable
        self.chapterState = chapterState
        self.requestPro = requestPro
        self.discard = discard
    }

    var body: some View {
        Section {
            Button(model.isInLibrary ? String(localized: "Remove from Library") : String(localized: "Add to Library"),
                   systemImage: model.isInLibrary ? "minus.circle" : "plus.circle") {
                Task {
                    if model.isInLibrary, let loss = await HonbakoRemovalLoss.of(model.manga.identifier) { removing = loss }
                    else { await model.toggleLibrary() }
                }
            }
            .disabled(model.busy)
            .accessibilityIdentifier("Honbako.Reader.Library")
            Menu {
                Button("Download This Chapter", systemImage: "arrow.down.circle") { download(all: false) }
                    .disabled(!sourceAvailable || model.chapter.locked)
                Button("Download All Chapters", systemImage: "arrow.down.to.line") { download(all: true) }
                    .disabled(!sourceAvailable)
                if !chapterState.underway.isEmpty {
                    Button("Cancel Downloads", systemImage: "xmark.circle") { cancelDownloads() }
                }
                if chapterState.hasCopies || model.hasDownloads {
                    Button("Fix Missing Pages", systemImage: "wrench.and.screwdriver") { fixMissingPages() }
                        .disabled(!sourceAvailable || repairing)
                    Button("Remove Offline Copies", systemImage: "trash", role: .destructive) { removingDownloads = true }
                }
            } label: { Label("Offline Reading", systemImage: "arrow.down.circle") }
            .disabled(model.busy)
            .accessibilityIdentifier("Honbako.Reader.Offline")
            if !chapterState.underway.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(chapterState.waitsForWiFi ? String(localized: "Waiting for Wi-Fi")
                            : chapterState.underway.count == 1 ? String(localized: "Downloading Chapter")
                            : String(localized: "Downloading \(chapterState.underway.count) Chapters"))
                        Spacer()
                        Button("Cancel", action: cancelDownloads).buttonStyle(.borderless)
                    }
                    .font(.subheadline)
                    ProgressView(value: chapterState.progress ?? 0)
                        .accessibilityIdentifier("Honbako.Reader.DownloadProgress")
                }
            }
            if chapterState.failed.count > 0 {
                HStack {
                    Text(chapterState.failed.count == 1 ? String(localized: "Download Failed")
                        : String(localized: "\(chapterState.failed.count) Downloads Failed"))
                        .font(.subheadline).honbakoPaperInk()
                    Spacer()
                    Button("Retry") {
                        guard pro.hasPro else { requestPro(.offline); return }
                        let failed = model.chapters.filter { chapterState.failed.contains($0.key) }
                        Task { await model.download(chosen: failed); await chapterState.refresh() }
                    }
                    .disabled(!sourceAvailable || model.busy)
                }
                .accessibilityIdentifier("Honbako.Reader.DownloadFailed")
            }
            if model.getsNewChapters {
                proSwitch("Download New Chapters", symbol: "arrow.down.to.line", isOn: savesNewChapters, turn: turnNewChapters)
                    .accessibilityIdentifier("Honbako.Reader.DownloadNew")
            }
            proSwitch("Notifications", symbol: "bell", isOn: hearsOfChapters, turn: turnNotifications)
                .accessibilityLabel("New Chapter Notifications")
                .accessibilityIdentifier("Honbako.Reader.Notify")
            if model.notificationsDenied {
                Button("Open Notification Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .accessibilityIdentifier("Honbako.Reader.NotificationSettings")
            }
            if let message = model.message { Text(message).font(.footnote).honbakoPaperInk() }
        }
        .task { await model.refresh() }
        .onChange(of: isTold, initial: true) { _, told in hearsOfChapters = told }
        .onChange(of: isSaved, initial: true) { _, saved in savesNewChapters = saved }
        .onReceive(NotificationCenter.default.publisher(for: .shelfChanged)) { _ in Task { await model.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: HonbakoProStore.entitlementChangedNotification)) { _ in Task { await model.refresh() } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.refresh() } } }
        .confirmationDialog("Remove offline copies?", isPresented: $removingDownloads, titleVisibility: .visible) {
            Button("Remove Downloads", role: .destructive) { Task { await model.removeDownloads(); await chapterState.refresh() } }
        } message: { Text("Your library and reading progress will be kept.") }
        .alert("Remove from Library?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { loss in
            Button("Remove", role: .destructive) {
                if loss == .files { discard() } else { Task { await model.toggleLibrary(); await chapterState.refresh() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { $0.message }
    }

    private func proSwitch(_ title: LocalizedStringKey, symbol: String, isOn: Bool, turn: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: turn)) {
            Label {
                HStack {
                    Text(title)
                    Spacer()
                    if !pro.hasPro { Text("Pro").honbakoPaperInk() }
                }
            } icon: { Image(systemName: symbol).foregroundStyle(.tint) }
            .honbakoReaderTint()
        }
        .tint(Color(uiColor: .systemGreen))
        .disabled(model.busy)
    }

    private var isSaved: Bool { model.isInLibrary && pro.hasPro && model.savesNewChapters }

    private func turnNewChapters(_ on: Bool) {
        savesNewChapters = on
        Task {
            if model.isInLibrary, !pro.hasPro { requestPro(.offline) } else { await model.setSavesNewChapters(on) }
            savesNewChapters = isSaved
        }
    }

    private var isTold: Bool { model.isInLibrary && pro.hasPro && model.notificationsEnabled && model.notificationsAuthorized }

    private func turnNotifications(_ on: Bool) {
        hearsOfChapters = on
        Task {
            if model.isInLibrary, !pro.hasPro { requestPro(.chapterAlerts) } else { await model.setNotifications(on) }
            hearsOfChapters = isTold
        }
    }

    private func download(all: Bool) {
        guard pro.hasPro else { requestPro(.offline); return }
        Task { await model.download(all: all); await chapterState.refresh() }
    }

    private func fixMissingPages() {
        guard pro.hasPro else { requestPro(.offline); return }
        repairing = true
        model.message = String(localized: "Checking downloaded chapters for missing pages…")
        Task {
            let result = await MissingPages().fix(model.manga, chapters: model.chapters)
            switch result {
            case let .savingAgain(count):
                model.message = count == 1 ? String(localized: "Downloading 1 chapter again with all its pages.")
                    : String(localized: "Downloading \(count) chapters again with all their pages.")
            case .nothingMissing:
                model.message = String(localized: "No downloaded chapters are missing pages.")
            case .sourceUnavailable:
                model.message = String(localized: "Couldn’t reach the source to check. Connect to the internet and try again.")
            }
            repairing = false
            await chapterState.refresh()
        }
    }

    private func cancelDownloads() {
        let identifiers = chapterState.underway.map {
            ChapterIdentifier(sourceKey: model.manga.sourceKey, mangaKey: model.manga.key, chapterKey: $0)
        }
        Task { await OfflineKeeper.shared.stop(identifiers); await chapterState.refresh() }
    }
}
