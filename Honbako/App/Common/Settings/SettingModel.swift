import Combine
import HonbakoKit
import SwiftUI

@MainActor
final class SettingModel: ObservableObject {
    let setting: Setting
    let source: HonbakoKit.Source?
    let key: String

    private let kept = KeptValues()
    private var shown: [String?]
    private var watch: AnyCancellable?
    private var news: Task<Void, Never>?

    init(setting: Setting, source: HonbakoKit.Source?) {
        self.setting = setting
        self.source = source
        key = Self.name(setting.key, in: source)
        shown = []
        shown = saved()
        watch = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.check() }
    }

    var isUsable: Bool {
        let isOn = { (name: String) in !["", "0", nil].contains(self.text(Self.name(name, in: self.source))) }
        return setting.needs.map(isOn) ?? true && !(setting.unless.map(isOn) ?? false)
    }

    func value<Value>(or initial: Value) -> Binding<Value> {
        Binding {
            self.kept[self.key] as? Value ?? initial
        } set: { value in
            self.kept[self.key] = value
            self.check()
        }
    }

    var isSignedIn: Bool { !(text(key) ?? "").isEmpty }

    func signIn(username: String, password: String) {
        kept[key + ".username"] = username
        kept[key + ".password"] = password
        markSignedIn()
    }

    func markSignedIn() {
        kept[key] = "logged_in"
        check()
    }

    func signOut() {
        for part in ["", ".username", ".password", ".keys", ".values"] { kept[key + part] = nil }
        check()
    }

    func check() {
        let now = saved()
        guard now != shown else { return }
        let changed = now.first != shown.first
        shown = now
        objectWillChange.send()
        if changed { announce() }
    }

    private func announce() {
        let (setting, source, key, value) = (setting, source, key, kept[key])
        news?.cancel()
        news = Task {
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            if let source, let name = setting.announces {
                do { try await source.settingChanged(notification: name) } catch {
                    AppLog.problem("The source could not take in a changed setting")
                }
            }
            let center = NotificationCenter.default
            for part in setting.refreshes { center.post(name: .init("refresh-\(part)"), object: nil) }
            center.post(name: .init(setting.announces ?? key), object: value)
        }
    }

    private func saved() -> [String?] {
        [key] .map(text) + [setting.needs, setting.unless].map { $0.flatMap { text(Self.name($0, in: source)) } }
    }

    private func text(_ key: String) -> String? {
        kept[key].map { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue ?? "\($0)" }
    }

    private static func name(_ key: String, in source: HonbakoKit.Source?) -> String {
        source.map { "\($0.key).\(key)" } ?? key
    }
}
