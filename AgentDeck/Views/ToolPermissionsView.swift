import SwiftUI
import UIKit

struct ToolPermissionsView: View {
    @StateObject private var permissions = ToolPermissionManager()

    var body: some View {
        List {
            Section {
                permissionRow(
                    title: "通知",
                    detail: "Agent 完成任务后发送本地通知",
                    systemImage: "bell.badge",
                    state: permissions.notifications
                ) {
                    await permissions.requestNotifications()
                }
                permissionRow(
                    title: "日历",
                    detail: "仅在确认后创建日历事件",
                    systemImage: "calendar.badge.plus",
                    state: permissions.calendar
                ) {
                    await permissions.requestCalendar()
                }
                permissionRow(
                    title: "提醒事项",
                    detail: "仅在确认后创建提醒事项",
                    systemImage: "checklist",
                    state: permissions.reminders
                ) {
                    await permissions.requestReminders()
                }
            } header: {
                Text("系统权限")
            } footer: {
                Text("AgentDeck 不会在未确认时修改日历或提醒事项。权限被拒绝后，可前往系统设置重新开启。")
            }

            Section("无需系统授权") {
                Label("网页搜索 · 由千问联网工具执行", systemImage: "globe")
                Label("内容总结 · 由千问模型执行", systemImage: "text.alignleft")
                Label("文件 · 保存在 App 本地目录", systemImage: "doc.text")
            }

            if permissions.notifications == .denied
                || permissions.calendar == .denied
                || permissions.reminders == .denied {
                Section {
                    Button("打开系统设置", systemImage: "gear") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                }
            }

            if let message = permissions.message {
                Section {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("工具权限")
        .navigationBarTitleDisplayMode(.inline)
        .task { await permissions.refresh() }
    }

    private func permissionRow(
        title: String,
        detail: String,
        systemImage: String,
        state: ToolPermissionState,
        request: @escaping () async -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(state.rawValue) {
                Task { await request() }
            }
            .buttonStyle(.bordered)
            .tint(state == .authorized ? .green : .primary)
            .disabled(state == .authorized)
        }
        .accessibilityElement(children: .combine)
    }
}
