import Foundation
import HonbakoKit

struct ServerSettings {
    let account: ServerAccount, name: String, address: String

    func sections(kind: String, like example: String, addressRefreshes: [String]) -> [SettingSection] {
        [
            .init("server.name", note: "server.name.info", rows: [
                .init("name", control: .text(.init(.name, placeholder: kind), initial: name), announces: "name_change"),
            ]),
            .init("server.address", note: "server.address.info", rows: [
                .init("server", control: .text(.init(.webAddress, placeholder: example), initial: address),
                      announces: "server_change", refreshes: addressRefreshes),
            ]),
        ]
    }

    var otherAddresses: [SettingSection] {
        guard !(account.typedAddress + address).isEmpty else { return [] }
        return [.init("server.otherAddresses", note: "server.otherAddresses.info", rows: [
            .init("mirrors", title: "server.otherAddresses", control: .lines(placeholder: "server.address")),
        ])]
    }

    static func changed(_ notice: String, of account: ServerAccount) async {
        switch notice {
        case "name_change":
            guard let name = tidied("name", of: account, { $0 }) else { return }
            await SourceList.shared.change(account.key, name: name)
        case "server_change":
            guard let address = tidied("server", of: account, { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }) else { return }
            await SourceList.shared.change(account.key, address: address)
        default: break
        }
    }

    private static func tidied(_ setting: String, of account: ServerAccount, _ tidy: (String) -> String) -> String? {
        let typed = account.setting(setting) as? String ?? ""
        let tidy = tidy(typed).trimmingCharacters(in: .whitespaces)
        if tidy == typed { return typed }
        UserDefaults.standard.set(tidy, forKey: "\(account.key).\(setting)")
        return nil
    }
}
