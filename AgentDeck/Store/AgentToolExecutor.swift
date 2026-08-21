import Foundation
import EventKit
import UserNotifications
import UIKit

struct AgentToolExecutionResult {
    let artifacts: [AgentArtifact]
    let completedActions: [String]
    let failedActions: [String]
    let completedRequestKeys: [String]
    let failedRequestKeys: [String]
    let messages: [String]
}

private actor ToolExecutionLedger {
    static let shared = ToolExecutionLedger()
    private let defaultsKey = "tool.execution.ledger.v1"

    func contains(_ key: String) -> Bool {
        Set(UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []).contains(key)
    }

    func markCompleted(_ key: String) {
        var keys = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        if !keys.contains(key) { keys.append(key) }
        UserDefaults.standard.set(Array(keys.suffix(1_000)), forKey: defaultsKey)
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}

actor AgentToolExecutor {
    static let shared = AgentToolExecutor()
    private let eventStore = EKEventStore()

    func clearExecutionHistory() async {
        await ToolExecutionLedger.shared.clear()
    }

    func execute(
        requests: [ToolRequest],
        card: AgentCard,
        input: String,
        result: String,
        scheduledDate: Date? = nil
    ) async -> AgentToolExecutionResult {
        var artifacts: [AgentArtifact] = []
        var completedActions: [String] = []
        var failedActions: [String] = []
        var completedRequestKeys: [String] = []
        var failedRequestKeys: [String] = []
        var messages: [String] = []

        for request in requests {
            let action = request.action
            do {
                if await ToolExecutionLedger.shared.contains(request.idempotencyKey) {
                    completedActions.append(action)
                    completedRequestKeys.append(request.idempotencyKey)
                    messages.append("“\(action)”此前已执行，已跳过重复写入。")
                    continue
                }
                _ = try ToolRegistry.shared.validateScope(of: request)
                switch request.toolType {
                case "file.create":
                    let artifact = try createMarkdownFile(request: request, card: card, input: input, result: result)
                    artifacts.append(artifact)
                    messages.append("报告已保存，可以预览或分享。")
                case "notification.create":
                    try await sendCompletionNotification(request: request, card: card)
                    messages.append("完成通知已发送。")
                case "calendar.create_event":
                    try await createCalendarEvent(
                        request: request,
                        card: card,
                        input: input,
                        result: result,
                        scheduledDate: scheduledDate
                    )
                    messages.append("日历事件已创建。")
                case "reminder.create":
                    try await createReminder(
                        request: request,
                        card: card,
                        input: input,
                        result: result,
                        scheduledDate: scheduledDate
                    )
                    messages.append("提醒事项已创建。")
                case "shortcut.run":
                    try await runShortcut(request: request)
                    messages.append("已交给 Apple 快捷指令执行。")
                default:
                    throw ToolRegistryError.unknownTool
                }
                await ToolExecutionLedger.shared.markCompleted(request.idempotencyKey)
                completedActions.append(action)
                completedRequestKeys.append(request.idempotencyKey)
            } catch {
                failedActions.append(action)
                failedRequestKeys.append(request.idempotencyKey)
                messages.append(error.localizedDescription)
            }
        }

        return AgentToolExecutionResult(
            artifacts: artifacts,
            completedActions: completedActions,
            failedActions: failedActions,
            completedRequestKeys: completedRequestKeys,
            failedRequestKeys: failedRequestKeys,
            messages: messages
        )
    }

    private func createMarkdownFile(
        request: ToolRequest,
        card: AgentCard,
        input: String,
        result: String
    ) throws -> AgentArtifact {
        let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let folderName = "AgentDeck Exports"
        let directory = documents.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let requestedName = request.parameters["fileName"] ?? card.name
        let safeName = requestedName
            .replacingOccurrences(of: #"[^\p{L}\p{N}_-]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "\(safeName.isEmpty ? "Agent" : safeName)-\(formatter.string(from: .now)).md"
        let relativePath = "\(folderName)/\(fileName)"
        let fileURL = documents.appendingPathComponent(relativePath)
        let dateText = Date.now.formatted(date: .long, time: .shortened)
        let markdown = """
        # \(card.name)

        生成时间：\(dateText)

        ## 任务

        \(input)

        ## 结果

        \(request.parameters["content"] ?? result)
        """
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        return AgentArtifact(name: fileName, relativePath: relativePath)
    }

    private func sendCompletionNotification(request: ToolRequest, card: AgentCard) async throws {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        var authorized = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional

        if settings.authorizationStatus == .notDetermined {
            authorized = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        }

        guard authorized else {
            throw AgentToolError.notificationsDenied
        }

        let content = UNMutableNotificationContent()
        content.title = request.parameters["title"] ?? "Agent 已完成"
        content.body = request.parameters["body"] ?? "“\(card.name)”的结果已经准备好。"
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "agentdeck-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try await center.add(request)
    }

    private func createCalendarEvent(
        request: ToolRequest,
        card: AgentCard,
        input: String,
        result: String,
        scheduledDate: Date?
    ) async throws {
        guard try await eventStore.requestWriteOnlyAccessToEvents() else {
            throw AgentToolError.calendarDenied
        }
        guard let calendar = eventStore.defaultCalendarForNewEvents else {
            throw AgentToolError.noCalendar
        }

        let startDate = scheduledDate
            ?? Self.date(from: request.parameters["startDate"])
            ?? Self.suggestedDate(card: card, input: input)
        let event = EKEvent(eventStore: eventStore)
        event.calendar = calendar
        event.title = request.parameters["title"] ?? card.name
        event.startDate = startDate
        let minutes = Double(request.parameters["durationMinutes"] ?? "60") ?? 60
        event.endDate = startDate.addingTimeInterval(max(minutes, 1) * 60)
        event.notes = String((request.parameters["notes"] ?? result).prefix(2_000))
        try eventStore.save(event, span: .thisEvent, commit: true)
    }

    private func createReminder(
        request: ToolRequest,
        card: AgentCard,
        input: String,
        result: String,
        scheduledDate: Date?
    ) async throws {
        guard try await eventStore.requestFullAccessToReminders() else {
            throw AgentToolError.remindersDenied
        }
        guard let calendar = eventStore.defaultCalendarForNewReminders() else {
            throw AgentToolError.noReminderList
        }

        let reminder = EKReminder(eventStore: eventStore)
        reminder.calendar = calendar
        reminder.title = String((request.parameters["title"] ?? (input.isEmpty ? card.name : input)).prefix(120))
        reminder.notes = String((request.parameters["notes"] ?? result).prefix(2_000))
        reminder.dueDateComponents = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: scheduledDate
                ?? Self.date(from: request.parameters["dueDate"])
                ?? Self.suggestedDate(card: card, input: input)
        )
        try eventStore.save(reminder, commit: true)
    }

    private func runShortcut(request: ToolRequest) async throws {
        guard
            let name = request.parameters["shortcutName"],
            !name.isEmpty,
            var components = URLComponents(string: "shortcuts://run-shortcut")
        else { throw AgentToolError.invalidShortcut }
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: request.parameters["input"] ?? "")
        ]
        guard let url = components.url else { throw AgentToolError.invalidShortcut }
        let opened = await UIApplication.shared.open(url)
        if !opened { throw AgentToolError.shortcutsUnavailable }
    }

    private static func date(from value: String?) -> Date? {
        guard let value else { return nil }
        return ISO8601DateFormatter().date(from: value)
    }

    static func suggestedDate(card: AgentCard, input: String) -> Date {
        let calendar = Calendar.current
        let now = Date.now
        var baseDate = now
        if input.contains("明天") {
            baseDate = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        }

        if let rule = card.effectiveScheduleRule,
           let scheduled = rule.nextRun(after: baseDate, calendar: calendar) {
            return scheduled
        }

        return calendar.date(byAdding: .hour, value: 1, to: baseDate) ?? baseDate
    }
}

private enum AgentToolError: LocalizedError {
    case notificationsDenied
    case calendarDenied
    case remindersDenied
    case noCalendar
    case noReminderList
    case invalidShortcut
    case shortcutsUnavailable

    var errorDescription: String? {
        switch self {
        case .notificationsDenied:
            "通知权限未开启，可在系统设置的 AgentDeck 页面中允许通知。"
        case .calendarDenied:
            "日历权限未开启，可在系统设置的 AgentDeck 页面中允许日历访问。"
        case .remindersDenied:
            "提醒事项权限未开启，可在系统设置的 AgentDeck 页面中允许访问。"
        case .noCalendar:
            "没有可写入的默认日历。"
        case .noReminderList:
            "没有可写入的默认提醒事项列表。"
        case .invalidShortcut:
            "快捷指令名称无效。"
        case .shortcutsUnavailable:
            "无法打开 Apple 快捷指令，请确认已安装并创建对应指令。"
        }
    }
}
