import SwiftUI
import UIKit
import UserNotifications

final class AgentDeckAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundRefreshManager.shared.register()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound, .badge]
    }


    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        NotificationCenter.default.post(name: .agentDeckPushToken, object: deviceToken)
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        NotificationCenter.default.post(
            name: .agentDeckPushRegistrationFailed,
            object: error.localizedDescription
        )
    }
}

extension Notification.Name {
    static let agentDeckPushToken = Notification.Name("AgentDeckPushToken")
    static let agentDeckPushRegistrationFailed = Notification.Name("AgentDeckPushRegistrationFailed")
}

@main
struct AgentDeckApp: App {
    @UIApplicationDelegateAdaptor(AgentDeckAppDelegate.self) private var appDelegate
    @StateObject private var store = AgentStore()
    @StateObject private var accountStore = CloudAccountStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environmentObject(accountStore)
                .tint(.primary)
                .task {
                    #if DEBUG
                    if !UserDefaults.standard.bool(forKey: "backup.selftest.schema2.completed") {
                        do {
                            try BackupService.runIsolatedSelfTests()
                            UserDefaults.standard.set(true, forKey: "backup.selftest.schema2.completed")
                        } catch {
                            assertionFailure("Backup self-test failed: \(error.localizedDescription)")
                        }
                    }
                    #endif
                    BackgroundRefreshManager.shared.configure(
                        store: store,
                        accountStore: accountStore
                    )
                }
                .onReceive(NotificationCenter.default.publisher(for: .agentDeckPushToken)) { note in
                    guard let data = note.object as? Data else { return }
                    Task { await accountStore.registerPushToken(data) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .agentDeckPushRegistrationFailed)) { note in
                    guard let message = note.object as? String else { return }
                    accountStore.reportPushRegistrationFailure(message)
                }
        }
    }
}
