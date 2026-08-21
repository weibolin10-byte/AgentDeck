import Foundation
import UIKit
import UserNotifications

@MainActor
final class CloudAccountStore: ObservableObject {
    enum SyncState: Equatable {
        case idle
        case connecting
        case syncing
        case synced
        case offline(String)
        case conflictResolved
    }

    @Published private(set) var account: DeviceAccount?
    @Published private(set) var state: SyncState = .idle
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var accountMessage: String?
    @Published private(set) var notificationStatus = "未开启"

    private let defaults: UserDefaults
    private let client: AgentAPIClient
    private var syncToken: String?
    private var cloudVersion: Int

    init(defaults: UserDefaults = .standard, client: AgentAPIClient = .shared) {
        self.defaults = defaults
        self.client = client
        syncToken = defaults.string(forKey: Keys.syncToken)
        cloudVersion = defaults.integer(forKey: Keys.cloudVersion)
        lastSyncedAt = defaults.object(forKey: Keys.lastSyncedAt) as? Date
        if
            let data = defaults.data(forKey: Keys.account),
            let storedAccount = try? JSONDecoder().decode(DeviceAccount.self, from: data)
        {
            account = storedAccount
        }
    }

    var statusTitle: String {
        switch state {
        case .idle: "等待同步"
        case .connecting: "正在建立本机账户…"
        case .syncing: "正在同步…"
        case .synced: "已同步"
        case .offline: "同步暂停"
        case .conflictResolved: "已采用云端最新版本"
        }
    }

    var statusDetail: String? {
        if case .offline(let message) = state { return message }
        return nil
    }

    func sync(store: AgentStore) async {
        guard state != .connecting, state != .syncing else { return }

        do {
            let token = try await ensureAccount()
            state = .syncing
            let remote = try await client.cloudSnapshot(syncToken: token)

            if cloudVersion == 0, remote.version > 0 {
                store.replaceAll(with: remote.cards)
                finish(version: remote.version, state: .synced)
                return
            }

            if remote.version != cloudVersion {
                store.replaceAll(with: remote.cards)
                finish(version: remote.version, state: .conflictResolved)
                return
            }

            if remote.cards == store.cards {
                finish(version: remote.version, state: .synced)
                return
            }

            let result = try await client.uploadCards(
                store.cards,
                baseVersion: remote.version,
                syncToken: token
            )
            if result.conflict {
                store.replaceAll(with: result.cards)
                finish(version: result.version, state: .conflictResolved)
            } else {
                finish(version: result.version, state: .synced)
            }
        } catch {
            state = .offline(error.localizedDescription)
        }
    }

    func linkApple(identityToken: String, nonce: String, displayName: String?) async {
        do {
            let token = try await ensureAccount()
            let response = try await client.linkAppleAccount(
                identityToken: identityToken,
                nonce: nonce,
                displayName: displayName,
                syncToken: token
            )
            account = response.account
            persistAccount(response.account)
            accountMessage = "Apple ID 已连接"
        } catch {
            accountMessage = error.localizedDescription
        }
    }

    func requestNotifications() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .badge, .sound]
            )
            guard granted else {
                notificationStatus = "未授权"
                return
            }
            notificationStatus = "正在注册…"
            UIApplication.shared.registerForRemoteNotifications()
        } catch {
            notificationStatus = "开启失败"
            accountMessage = error.localizedDescription
        }
    }

    func registerPushToken(_ tokenData: Data) async {
        let hex = tokenData.map { String(format: "%02x", $0) }.joined()
        do {
            let token = try await ensureAccount()
            try await client.registerPushToken(hex, syncToken: token)
            notificationStatus = "已开启"
        } catch {
            notificationStatus = "注册失败"
            accountMessage = error.localizedDescription
        }
    }

    func reportPushRegistrationFailure(_ message: String) {
        notificationStatus = "注册失败"
        accountMessage = message
    }

    func clearLocalState() {
        for key in [Keys.deviceID, Keys.syncToken, Keys.account, Keys.cloudVersion, Keys.lastSyncedAt] {
            defaults.removeObject(forKey: key)
        }
        account = nil
        syncToken = nil
        cloudVersion = 0
        lastSyncedAt = nil
        accountMessage = nil
        state = .idle
        notificationStatus = "未开启"
    }

    private func ensureAccount() async throws -> String {
        if let syncToken, account != nil { return syncToken }

        state = .connecting
        let deviceID = storedDeviceID()
        let registration = try await client.registerDevice(
            deviceID: deviceID,
            deviceName: UIDevice.current.name
        )
        account = registration.account
        syncToken = registration.syncToken
        defaults.set(registration.syncToken, forKey: Keys.syncToken)
        persistAccount(registration.account)
        return registration.syncToken
    }

    private func storedDeviceID() -> String {
        if let existing = defaults.string(forKey: Keys.deviceID) { return existing }
        let created = UUID().uuidString
        defaults.set(created, forKey: Keys.deviceID)
        return created
    }

    private func finish(version: Int, state: SyncState) {
        cloudVersion = version
        lastSyncedAt = .now
        self.state = state
        defaults.set(version, forKey: Keys.cloudVersion)
        defaults.set(lastSyncedAt, forKey: Keys.lastSyncedAt)
    }

    private func persistAccount(_ account: DeviceAccount) {
        if let data = try? JSONEncoder().encode(account) {
            defaults.set(data, forKey: Keys.account)
        }
    }

    private enum Keys {
        static let deviceID = "cloud.deviceID"
        static let syncToken = "cloud.syncToken"
        static let account = "cloud.account"
        static let cloudVersion = "cloud.version"
        static let lastSyncedAt = "cloud.lastSyncedAt"
    }
}
