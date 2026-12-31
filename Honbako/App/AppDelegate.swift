import CoreData
import SwiftUI
import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if DEBUG
        HonbakoLoadProbe.mark("delegate")
        #endif
        HonbakoDefaults.register()
        LibraryDatabase.open()
        PictureLoading.setUp()
        HonbakoFirstShelf.prepare(screenful: UIDevice.current.userInterfaceIdiom == .pad ? 24 : 12)
        _ = HonbakoReadingProvenance.currentDevice

        CloudSyncStatus.shared.start()
        LibraryCopies.shared.register()
        ChapterWatch.shared.register()
        #if HONBAKO_JAVA_EXTENSIONS
        JavaExtensionUpdates.register()
        #endif

        application.applicationSupportsShakeToEdit = true
        ReaderTemporaryPageStore.removeAllSessions()
        migrateSettingsOnce()

        UNUserNotificationCenter.current().delegate = self
        NewChapterNews.shared.follow()
        Task { for await connection in Connection.changes { await OfflineKeeper.shared.connectionChanged(to: connection) } }

        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            Task { await OfflineKeeper.shared.appIsBehind() }
        }

        Task {
            try? await Task.sleep(for: .seconds(1))
            Self.startProStore()
        }

        HonbakoWatchTurns.shared.start()
        HonbakoRemoteHost.shared.start()

        let interruptedRefresh = AppNotes.isLookingForChapters.value
        if interruptedRefresh { AppNotes.isLookingForChapters.value = false }

        Task.detached(priority: .utility) { SavedCovers.mend() }
        Task {
            _ = await LibraryDatabase.ready()
            HonbakoCloudSyncAccess.shareNote()
            await recoverPendingChapterDeletions()
            await HonbakoCatalogBootstrap.shared.prepare()

            Task { await LibraryCopies.shared.keepUp() }
            OfflineShelf.device.leaveOutOfBackup()
            Task {
                if application.applicationState == .background { await OfflineKeeper.shared.appIsBehind() }
                await OfflineKeeper.shared.carryOn()
                await repairDownloadsLater()
            }
            Task {
                if interruptedRefresh {
                    await ChapterWatch.shared.look()
                } else {
                    await ChapterWatch.shared.plan()
                }
            }

            ServerPlaces.start()
            HonbakoChapterAlerts.shared.start()
            HonbakoChapterPageListCache.lookAfterKeptLists()
            #if HONBAKO_JAVA_EXTENSIONS
            Task { await JavaExtensionConfigStore.shared.refreshIfStale() }
            JavaExtensionUpdates.shared.start()
            #endif
            #if DEBUG && HONBAKO_JAVA_EXTENSIONS
            JavaExtensionSelfTest.runIfRequested()
            #endif
            await NotificationManager.shared.deliverPendingNotifications()
        }
        return true
    }

    static func startProStore() {
        #if DEBUG
        guard !ProcessInfo.processInfo.arguments.contains("--honbako-storekit-tests") else { return }
        #endif
        HonbakoProStore.shared.start()
    }

    private func repairDownloadsLater() async {
        repeat {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        } while AppFront.window?.rootViewController?.presentedViewController is HonbakoDirectReaderController
        Task.detached(priority: .background) {
            await HonbakoSourceUrgency.$current.withValue(.background) {
                await MissingPages().fixAll()
            }
        }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if #available(iOS 27.0, *), options.sceneAccessoryUserInfo is HonbakoCoverDisplayModel {
            let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
            configuration.sceneClass = UIWindowScene.self
            configuration.delegateClass = HonbakoCoverDisplaySceneDelegate.self
            return configuration
        }
        guard session.role == .windowApplication else {
            return UISceneConfiguration(name: nil, sessionRole: session.role)
        }
        let configuration = UISceneConfiguration(name: "Default Configuration", sessionRole: session.role)
        configuration.sceneClass = UIWindowScene.self
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if window?.rootViewController is HonbakoCoverDisplayHostingController { return .portrait }
        return ReaderRotation.allowed(in: window)
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        HonbakoAutomationService.shared.receivePushToken(deviceToken)
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let content = notification.request.content
        if HonbakoAutomationPush.isRequest(content.userInfo) {
            completionHandler([])
        } else if content.categoryIdentifier == NotificationManager.category {
            Task { @MainActor in
                completionHandler(UIApplication.shared.applicationState == .active ? [.list] : [.banner, .sound, .list])
            }
        } else {
            completionHandler([.banner, .sound, .list])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let content = response.notification.request.content
        guard let url = NotificationManager.destination(category: content.categoryIdentifier,
                                                        userInfo: content.userInfo) else {
            completionHandler()
            return
        }
        Task { @MainActor in
            defer { completionHandler() }
            await SourceList.shared.ready()
            OpenedLink.follow(url)
        }
    }
}

extension AppDelegate {
    private func migrateSettingsOnce() {
        let key = "Honbako.Settings.MigratedBuild"
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              UserDefaults.standard.string(forKey: key) != build else { return }
        HonbakoSecrets.migrate(defaults: .standard)
        Task.detached(priority: .utility) {
            if HonbakoSecrets.backend.upgradeStoredItems() { UserDefaults.standard.set(build, forKey: key) }
        }
    }

    private func recoverPendingChapterDeletions() async {
        await ReadDownloads.clear()?.value
    }
}
