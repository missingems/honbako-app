import HonbakoKit
import Combine
import Foundation
import UserNotifications

@MainActor
final class HonbakoReaderActionsModel: ObservableObject {
    @Published private(set) var isInLibrary = false
    @Published private(set) var hasDownloads = false
    @Published private(set) var savesNewChapters = false
    @Published private(set) var notificationsEnabled = true
    @Published private(set) var notificationsAuthorized = false
    @Published private(set) var notificationsDenied = false
    @Published private(set) var busy = false
    @Published var message: String?
    let manga: HonbakoKit.Manga
    let chapter: HonbakoKit.Chapter
    let chapters: [HonbakoKit.Chapter]

    init(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter, chapters: [HonbakoKit.Chapter]) {
        self.manga = manga
        self.chapter = chapter
        self.chapters = chapters
    }

    func refresh() async {
        let identifier = manga.identifier
        isInLibrary = await LibraryDatabase.shared.container.offMain { context in
            context.book(identifier).isOnShelf
        }
        hasDownloads = await !OfflineShelf.device.names(of: identifier).isEmpty
        savesNewChapters = await NewChapterDownloads.shared.isOn(identifier)
        notificationsEnabled = HonbakoChapterAlerts.preferenceEnabled(for: manga.identifier)
        let permission = await NotificationManager.shared.authorizationStatus()
        notificationsAuthorized = permission == .authorized || permission == .provisional || permission == .ephemeral
        notificationsDenied = permission == .denied
    }

    func toggleLibrary() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if isInLibrary {
            await Shelf.remove([manga.identifier])
        } else {
            var payload = manga
            payload.chapters = chapters
            await Shelf.add(payload, chapters: chapters)
            await HonbakoChapterAlerts.shared.didAddToLibrary(manga.identifier)
        }
        await refresh()
    }

    func download(all: Bool) async {
        guard !busy, HonbakoProStore.shared.hasPro else { return }
        busy = true
        defer { busy = false }
        let chosen = all ? chapters.filter { !$0.locked } : [chapter].filter { !$0.locked }
        guard !chosen.isEmpty else { message = String(localized: "This source has no downloadable chapters."); return }
        await NewChapterDownloads.shared.keep(all ? chosen.reversed() : chosen, of: manga)
        message = nil
        await refresh()
    }

    func removeDownloads() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await OfflineKeeper.shared.remove(manga.identifier)
        message = String(localized: "Offline copies removed.")
        await refresh()
    }

    func download(chosen: [HonbakoKit.Chapter]) async {
        guard !busy, HonbakoProStore.shared.hasPro else { return }
        busy = true
        defer { busy = false }
        await NewChapterDownloads.shared.keep(chosen.filter { !$0.locked }, of: manga)
        message = nil
        await refresh()
    }

    var getsNewChapters: Bool { manga.sourceKey != FilesSource.key }

    func setSavesNewChapters(_ on: Bool) async {
        guard !busy else { return }
        guard isInLibrary else {
            message = String(localized: "Add this manga to your library to download new chapters.")
            return
        }
        guard HonbakoProStore.shared.hasPro else { return }
        busy = true
        defer { busy = false }
        await NewChapterDownloads.shared.turn(on, for: manga.identifier)
        if on { Task { await HonbakoChapterAlerts.shared.updateAvailability() } }
        message = nil
        await refresh()
    }

    func setNotifications(_ enabled: Bool) async {
        guard !busy else { return }
        guard isInLibrary else {
            message = String(localized: "Add this manga to your library to enable chapter alerts.")
            return
        }
        guard HonbakoProStore.shared.hasPro else {
            message = String(localized: "Chapter notifications require Honbako Pro.")
            return
        }
        busy = true
        defer { busy = false }
        await HonbakoChapterAlerts.shared.setEnabled(enabled, for: manga.identifier)
        await refresh()
        if !enabled || notificationsAuthorized {
            message = nil
        } else if notificationsDenied {
            message = String(localized: "Allow notifications for Honbako in System Settings to receive chapter alerts.")
        } else {
            message = String(localized: "Notification permission wasn’t granted. Try again when you’re ready.")
        }
    }
}
