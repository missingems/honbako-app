#if HONBAKO_APP
import UIKit

enum JavaExtensionReinstallPrompt {
    enum Choice {
        case install, showRepositories, cancel
    }

    static func title(extensionName: String) -> String {
        String(localized: "Install “\(extensionName)” Again?")
    }

    static func message(repositoryName: String, host: String) -> String {
        String(localized: "This book’s source isn’t installed. Honbako can install its extension again from a repository you added: \(repositoryName) (\(host)).")
    }

    static func alert(for offer: JavaExtensionRepositories.Offer, choose: @escaping (Choice) -> Void) -> UIAlertController {
        let repository = offer.repository
        let alert = UIAlertController(
            title: title(extensionName: offer.package.name),
            message: message(repositoryName: repository.name, host: repository.indexURL.host ?? repository.indexURL.absoluteString),
            preferredStyle: .alert)
        let install = UIAlertAction(title: String(localized: "Install"), style: .default) { _ in choose(.install) }
        alert.addAction(install)
        alert.addAction(UIAlertAction(title: String(localized: "Show Repositories"), style: .default) { _ in choose(.showRepositories) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in choose(.cancel) })
        alert.preferredAction = install
        alert.view.accessibilityIdentifier = "Honbako.Reinstall.Prompt"
        return alert
    }
}
#endif
