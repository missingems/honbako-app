import SwiftUI
import UIKit

@MainActor
enum OpenedLink {
    static func follow(_ link: URL) {
        guard link.scheme?.lowercased() != "honbako" else { return followOwn(link) }
        switch link.pathExtension.lowercased() {
        case "aib", "json": offerToPutBack(link)
        case let kind where BookFile.Kind(rawValue: kind) != nil: Task { await importBook(link) }
        default: break
        }
    }

    private static func followOwn(_ link: URL) {
        switch link.host() {
        case "widget":
            if link.path == "/pro" { AppDelegate.startProStore() }
            (AppFront.window?.rootViewController as? HonbakoGridViewController)?.openWidgetURL(link)
        case "mcp-authorize":
            if let request = HonbakoRemoteMCP.authorizationID(from: link) { AppFront.show(HonbakoMCPAuthorizationView(requestID: request)) }
        default:
            break
        }
    }

    private static func importBook(_ file: URL) async {
        OwnFiles.clearInbox()
        guard await SourceList.shared.hasFiles() else {
            return AppFront.say("import.failed.title", String(localized: "Couldn’t prepare file import. Try again."))
        }
        if let book = await PickedFile.look(at: file) {
            AppFront.show(LocalFileImportView(file: book).onDisappear { OwnFiles.drop(file) })
        } else {
            AppFront.say("import.failed.title", PickedFile.refusal(of: file))
            OwnFiles.drop(file)
        }
    }

    private static func offerToPutBack(_ file: URL) {
        guard let copy = LibraryCopies.shared.open(file) else {
            return AppFront.say("import.failed.title", NSLocalizedString("backup.unreadable"))
        }
        let day = copy.made.formatted(date: .long, time: .shortened)
        AppFront.say("backup.restore.title", String(format: NSLocalizedString("backup.restore.message"), day), answers: [
            UIAlertAction(title: NSLocalizedString("general.cancel"), style: .cancel),
            UIAlertAction(title: NSLocalizedString("backup.restore"), style: .destructive) { _ in Task { await putBack(copy) } }
        ])
    }

    private static func putBack(_ copy: LibraryCopy) async {
        switch await AppFront.wait(for: { await LibraryCopies.shared.putBack(copy) }) {
        case .failed:
            AppFront.say("backup.failed.title", NSLocalizedString("backup.failed.message"))
        case .putBack(let missing):
            if missing.isEmpty { return }
            let lines = [NSLocalizedString("backup.missingSources.message")] + missing
            AppFront.say("backup.missingSources.title", lines.joined(separator: "\n"))
        }
    }
}
