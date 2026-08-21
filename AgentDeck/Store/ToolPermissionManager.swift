import EventKit
import Foundation
import UserNotifications

enum ToolPermissionState: String {
    case notDetermined = "未请求"
    case authorized = "已允许"
    case denied = "未允许"

    var systemImage: String {
        switch self {
        case .notDetermined: "questionmark.circle"
        case .authorized: "checkmark.circle.fill"
        case .denied: "exclamationmark.circle.fill"
        }
    }
}

@MainActor
final class ToolPermissionManager: ObservableObject {
    @Published private(set) var notifications: ToolPermissionState = .notDetermined
    @Published private(set) var calendar: ToolPermissionState = .notDetermined
    @Published private(set) var reminders: ToolPermissionState = .notDetermined
    @Published private(set) var message: String?

    private let eventStore = EKEventStore()

    func refresh() async {
        let notificationSettings = await UNUserNotificationCenter.current().notificationSettings()
        notifications = switch notificationSettings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: .authorized
        case .denied: .denied
        default: .notDetermined
        }
        calendar = Self.state(for: EKEventStore.authorizationStatus(for: .event))
        reminders = Self.state(for: EKEventStore.authorizationStatus(for: .reminder))
    }

    func requestNotifications() async {
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .sound, .badge]
            )
            await refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    func requestCalendar() async {
        do {
            _ = try await eventStore.requestWriteOnlyAccessToEvents()
            await refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    func requestReminders() async {
        do {
            _ = try await eventStore.requestFullAccessToReminders()
            await refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    private static func state(for status: EKAuthorizationStatus) -> ToolPermissionState {
        switch status {
        case .authorized, .fullAccess, .writeOnly: .authorized
        case .denied, .restricted: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }
}
