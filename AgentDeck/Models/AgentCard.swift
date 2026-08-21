import Foundation
import SwiftUI

enum AgentCategory: String, Codable, CaseIterable, Identifiable {
    case research = "Research"
    case automation = "Automation"
    case creation = "Creation"
    case memory = "Memory"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .research: "sparkle.magnifyingglass"
        case .automation: "clock.arrow.circlepath"
        case .creation: "wand.and.stars"
        case .memory: "brain.head.profile"
        }
    }
}

enum AgentTheme: String, Codable, CaseIterable, Identifiable {
    case lavender
    case acid
    case cobalt
    case coral
    case mint
    case ink

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .lavender: Color(red: 0.80, green: 0.62, blue: 0.96)
        case .acid: Color(red: 0.84, green: 1.00, blue: 0.20)
        case .cobalt: Color(red: 0.19, green: 0.30, blue: 0.82)
        case .coral: Color(red: 1.00, green: 0.29, blue: 0.17)
        case .mint: Color(red: 0.36, green: 0.86, blue: 0.76)
        case .ink: Color(red: 0.10, green: 0.10, blue: 0.12)
        }
    }

    var foregroundColor: Color {
        switch self {
        case .cobalt, .coral, .ink: .white
        default: Color(red: 0.08, green: 0.08, blue: 0.09)
        }
    }
}

struct AgentTool: Codable, Hashable, Identifiable {
    var id: String { name }
    let name: String
    let systemImage: String
    let detail: String

    static let webSearch = AgentTool(
        name: "网页搜索",
        systemImage: "globe",
        detail: "搜索并阅读公开网页"
    )
    static let summarize = AgentTool(
        name: "内容总结",
        systemImage: "text.alignleft",
        detail: "提炼重点并生成结构化内容"
    )
    static let notifications = AgentTool(
        name: "通知",
        systemImage: "bell.badge",
        detail: "完成任务后发送提醒"
    )
    static let files = AgentTool(
        name: "文件",
        systemImage: "doc.text",
        detail: "读取并生成本地文件"
    )
    static let calendar = AgentTool(
        name: "日历",
        systemImage: "calendar.badge.plus",
        detail: "确认后创建系统日历事件"
    )
    static let reminders = AgentTool(
        name: "提醒事项",
        systemImage: "checklist",
        detail: "确认后创建系统提醒事项"
    )
    static let shortcuts = AgentTool(
        name: "快捷指令",
        systemImage: "square.stack.3d.up.fill",
        detail: "确认后把结果传给 Apple 快捷指令"
    )

    static let available: [AgentTool] = [
        .webSearch, .summarize, .notifications, .files, .calendar, .reminders, .shortcuts
    ]
}

enum ToolRiskLevel: String, Codable, Hashable, CaseIterable {
    case low
    case medium
    case high

    var title: String {
        switch self {
        case .low: "低风险"
        case .medium: "需确认"
        case .high: "高风险"
        }
    }
}

struct ToolRequest: Codable, Hashable, Identifiable {
    let id: UUID
    let toolType: String
    let action: String
    var parameters: [String: String]
    let riskLevel: ToolRiskLevel
    let previewText: String
    let idempotencyKey: String
    let createdAt: Date
    let editableParameters: [String]

    init(
        id: UUID = UUID(),
        toolType: String,
        action: String,
        parameters: [String: String],
        riskLevel: ToolRiskLevel,
        previewText: String,
        idempotencyKey: String,
        createdAt: Date = .now,
        editableParameters: [String] = []
    ) {
        self.id = id
        self.toolType = toolType
        self.action = action
        self.parameters = parameters
        self.riskLevel = riskLevel
        self.previewText = previewText
        self.idempotencyKey = idempotencyKey
        self.createdAt = createdAt
        self.editableParameters = editableParameters
    }

    static func legacy(action: String, runID: UUID, input: String, result: String) -> ToolRequest {
        let toolType: String
        let risk: ToolRiskLevel
        var parameters: [String: String]
        let editableParameters: [String]
        let suggestedDate = ISO8601DateFormatter().string(from: Date.now.addingTimeInterval(60 * 60))
        switch action {
        case AgentTool.notifications.name:
            toolType = "notification.create"
            risk = .low
            parameters = ["title": "Agent 已完成", "body": "任务结果已经准备好。"]
            editableParameters = ["title", "body"]
        case AgentTool.files.name:
            toolType = "file.create"
            risk = .low
            parameters = ["fileName": "Agent.md", "content": result, "target": "AgentDeck Exports"]
            editableParameters = ["fileName"]
        case AgentTool.calendar.name:
            toolType = "calendar.create_event"
            risk = .medium
            parameters = ["title": input, "startDate": suggestedDate, "durationMinutes": "60", "notes": result, "target": "系统默认日历"]
            editableParameters = ["title", "startDate", "durationMinutes", "notes"]
        case AgentTool.reminders.name:
            toolType = "reminder.create"
            risk = .medium
            parameters = ["title": input, "dueDate": suggestedDate, "notes": result, "target": "系统默认提醒列表"]
            editableParameters = ["title", "dueDate", "notes"]
        case AgentTool.shortcuts.name:
            toolType = "shortcut.run"
            risk = .medium
            parameters = ["shortcutName": "AgentDeck 接收结果", "input": result]
            editableParameters = ["shortcutName"]
        default:
            toolType = "legacy.unknown"
            risk = .high
            parameters = ["content": result]
            editableParameters = []
        }
        return ToolRequest(
            toolType: toolType,
            action: action,
            parameters: parameters,
            riskLevel: risk,
            previewText: "执行“\(action)”操作",
            idempotencyKey: "legacy:\(runID.uuidString):\(action)",
            editableParameters: editableParameters
        )
    }
}

enum AgentRunStepStatus: String, Codable, Hashable {
    case pending
    case running
    case completed
    case failed
    case cancelled
}

struct AgentRunStep: Codable, Hashable, Identifiable {
    let id: UUID
    let title: String
    let detail: String?
    let actionName: String?
    let status: AgentRunStepStatus
    let date: Date

    init(
        id: UUID = UUID(),
        title: String,
        detail: String? = nil,
        actionName: String? = nil,
        status: AgentRunStepStatus,
        date: Date = .now
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.actionName = actionName
        self.status = status
        self.date = date
    }

    func updating(status: AgentRunStepStatus, detail: String? = nil) -> AgentRunStep {
        AgentRunStep(
            id: id,
            title: title,
            detail: detail ?? self.detail,
            actionName: actionName,
            status: status,
            date: .now
        )
    }
}

struct AgentRun: Codable, Identifiable, Hashable {
    let id: UUID
    let date: Date
    let input: String?
    let summary: String
    let result: String?
    let sources: [AgentResultSource]?
    let pendingActions: [String]?
    let toolRequests: [ToolRequest]?
    let usedTools: [String]?
    let totalTokens: Int?
    let artifacts: [AgentArtifact]?
    let completedActions: [String]?
    let steps: [AgentRunStep]?
    let durationSeconds: Double?
    let scheduledExecutionID: String?
    let succeeded: Bool
    let errorMessage: String?

    init(
        id: UUID = UUID(),
        date: Date = .now,
        input: String? = nil,
        summary: String,
        result: String? = nil,
        sources: [AgentResultSource]? = nil,
        pendingActions: [String]? = nil,
        toolRequests: [ToolRequest]? = nil,
        usedTools: [String]? = nil,
        totalTokens: Int? = nil,
        artifacts: [AgentArtifact]? = nil,
        completedActions: [String]? = nil,
        steps: [AgentRunStep]? = nil,
        durationSeconds: Double? = nil,
        scheduledExecutionID: String? = nil,
        succeeded: Bool = true,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.date = date
        self.input = input
        self.summary = summary
        self.result = result
        self.sources = sources
        self.pendingActions = pendingActions
        self.toolRequests = toolRequests
        self.usedTools = usedTools
        self.totalTokens = totalTokens
        self.artifacts = artifacts
        self.completedActions = completedActions
        self.steps = steps
        self.durationSeconds = durationSeconds
        self.scheduledExecutionID = scheduledExecutionID
        self.succeeded = succeeded
        self.errorMessage = errorMessage
    }

    func applyingToolExecution(
        artifacts: [AgentArtifact],
        completedActions: [String],
        remainingActions: [String],
        failedActions: [String] = [],
        completedRequestKeys: [String] = [],
        failedRequestKeys: [String] = []
    ) -> AgentRun {
        let remainingRequests = completedRequestKeys.isEmpty
            ? toolRequests?.filter { remainingActions.contains($0.action) }
            : effectiveToolRequests.filter { !completedRequestKeys.contains($0.idempotencyKey) }
        let resolvedRemainingActions = remainingRequests?.map(\.action) ?? remainingActions
        let updatedSteps = (steps ?? []).map { step in
            guard let actionName = step.actionName else { return step }
            if completedActions.contains(actionName) {
                return step.updating(status: .completed, detail: "已在 iPhone 上执行")
            }
            if failedActions.contains(actionName) {
                return step.updating(status: .failed, detail: "执行失败，可稍后重试")
            }
            return step
        }
        return AgentRun(
            id: id,
            date: date,
            input: input,
            summary: summary,
            result: result,
            sources: sources,
            pendingActions: resolvedRemainingActions,
            toolRequests: remainingRequests,
            usedTools: usedTools,
            totalTokens: totalTokens,
            artifacts: (self.artifacts ?? []) + artifacts,
            completedActions: Array(Set((self.completedActions ?? []) + completedActions)).sorted(),
            steps: updatedSteps,
            durationSeconds: durationSeconds,
            scheduledExecutionID: scheduledExecutionID,
            succeeded: succeeded,
            errorMessage: errorMessage
        )
    }

    func rejectingPendingAction(_ action: String) -> AgentRun {
        let remainingActions = (pendingActions ?? []).filter { $0 != action }
        let updatedSteps = (steps ?? []).map { step in
            guard step.actionName == action else { return step }
            return step.updating(status: .cancelled, detail: "已由你拒绝")
        }
        return AgentRun(
            id: id,
            date: date,
            input: input,
            summary: summary,
            result: result,
            sources: sources,
            pendingActions: remainingActions,
            toolRequests: toolRequests?.filter { remainingActions.contains($0.action) },
            usedTools: usedTools,
            totalTokens: totalTokens,
            artifacts: artifacts,
            completedActions: completedActions,
            steps: updatedSteps,
            durationSeconds: durationSeconds,
            scheduledExecutionID: scheduledExecutionID,
            succeeded: succeeded,
            errorMessage: errorMessage
        )
    }

    func rejectingToolRequest(_ request: ToolRequest) -> AgentRun {
        let remainingRequests = effectiveToolRequests.filter { $0.id != request.id }
        let updatedSteps = (steps ?? []).map { step in
            guard step.actionName == request.action else { return step }
            return step.updating(status: .cancelled, detail: "已由你拒绝")
        }
        return AgentRun(
            id: id,
            date: date,
            input: input,
            summary: summary,
            result: result,
            sources: sources,
            pendingActions: remainingRequests.map(\.action),
            toolRequests: remainingRequests,
            usedTools: usedTools,
            totalTokens: totalTokens,
            artifacts: artifacts,
            completedActions: completedActions,
            steps: updatedSteps,
            durationSeconds: durationSeconds,
            scheduledExecutionID: scheduledExecutionID,
            succeeded: succeeded,
            errorMessage: errorMessage
        )
    }

    func replacingArtifacts(_ artifacts: [AgentArtifact]) -> AgentRun {
        AgentRun(
            id: id,
            date: date,
            input: input,
            summary: summary,
            result: result,
            sources: sources,
            pendingActions: pendingActions,
            toolRequests: toolRequests,
            usedTools: usedTools,
            totalTokens: totalTokens,
            artifacts: artifacts,
            completedActions: completedActions,
            steps: steps,
            durationSeconds: durationSeconds,
            scheduledExecutionID: scheduledExecutionID,
            succeeded: succeeded,
            errorMessage: errorMessage
        )
    }

    var effectiveToolRequests: [ToolRequest] {
        if let toolRequests, !toolRequests.isEmpty { return toolRequests }
        guard let result else { return [] }
        return (pendingActions ?? []).map {
            ToolRequest.legacy(
                action: $0,
                runID: id,
                input: input ?? "Agent 任务",
                result: result
            )
        }
    }
}

struct AgentResultSource: Codable, Hashable, Identifiable {
    var id: String { url }
    let title: String
    let url: String
}

struct AgentArtifact: Codable, Hashable, Identifiable {
    let id: UUID
    let name: String
    let relativePath: String
    let contentType: String

    init(
        id: UUID = UUID(),
        name: String,
        relativePath: String,
        contentType: String = "text/markdown"
    ) {
        self.id = id
        self.name = name
        self.relativePath = relativePath
        self.contentType = contentType
    }

    var fileURL: URL {
        let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return documents.appendingPathComponent(relativePath)
    }

    func renamed(name: String, relativePath: String) -> AgentArtifact {
        AgentArtifact(id: id, name: name, relativePath: relativePath, contentType: contentType)
    }
}

enum AgentScheduleKind: String, Codable, CaseIterable, Identifiable {
    case daily
    case weekdays
    case weekly
    case once

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: "每天"
        case .weekdays: "工作日"
        case .weekly: "每周"
        case .once: "一次性"
        }
    }
}

enum AgentMissedRunPolicy: String, Codable, CaseIterable, Identifiable {
    case skip
    case runWhenAvailable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .skip: "跳过"
        case .runWhenAvailable: "恢复后补跑"
        }
    }
}

struct AgentScheduleRule: Codable, Hashable {
    var kind: AgentScheduleKind
    var hour: Int
    var minute: Int
    var weekdays: Set<Int>
    var onceDate: Date?
    var missedRunPolicy: AgentMissedRunPolicy

    init(
        kind: AgentScheduleKind = .daily,
        hour: Int = 9,
        minute: Int = 0,
        weekdays: Set<Int> = [2],
        onceDate: Date? = nil,
        missedRunPolicy: AgentMissedRunPolicy = .runWhenAvailable
    ) {
        self.kind = kind
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.weekdays = weekdays.isEmpty ? [2] : weekdays
        self.onceDate = onceDate
        self.missedRunPolicy = missedRunPolicy
    }

    static func daily(at date: Date = .now) -> AgentScheduleRule {
        let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
        return AgentScheduleRule(
            hour: components.hour ?? 9,
            minute: components.minute ?? 0
        )
    }

    static func legacy(_ value: String?) -> AgentScheduleRule? {
        guard
            let value,
            let range = value.range(of: #"\d{2}:\d{2}"#, options: .regularExpression)
        else { return nil }
        let parts = value[range].split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, parts[0] < 24, parts[1] < 60 else { return nil }
        if value.contains("工作日") {
            return AgentScheduleRule(kind: .weekdays, hour: parts[0], minute: parts[1])
        }
        if value.contains("每周") {
            return AgentScheduleRule(kind: .weekly, hour: parts[0], minute: parts[1])
        }
        return AgentScheduleRule(kind: .daily, hour: parts[0], minute: parts[1])
    }

    var displayText: String {
        let time = String(format: "%02d:%02d", hour, minute)
        switch kind {
        case .daily:
            return "每天 \(time)"
        case .weekdays:
            return "工作日 \(time)"
        case .weekly:
            let days = weekdays.sorted().map(Self.weekdayName).joined(separator: "、")
            return "每周\(days) \(time)"
        case .once:
            guard let onceDate else { return "一次性 \(time)" }
            return "一次性 " + onceDate.formatted(.dateTime.month().day().hour().minute())
        }
    }

    var legacyString: String { displayText }

    func nextRun(after date: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        if kind == .once {
            guard let onceDate, onceDate > date else { return nil }
            return onceDate
        }
        for offset in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: date),
                  let candidate = calendar.date(
                    bySettingHour: hour,
                    minute: minute,
                    second: 0,
                    of: day
                  ), candidate > date else { continue }
            if runs(on: candidate, calendar: calendar) { return candidate }
        }
        return nil
    }

    func mostRecentRun(onOrBefore date: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        if kind == .once {
            guard let onceDate, onceDate <= date else { return nil }
            return onceDate
        }
        for offset in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: date),
                  let candidate = calendar.date(
                    bySettingHour: hour,
                    minute: minute,
                    second: 0,
                    of: day
                  ), candidate <= date else { continue }
            if runs(on: candidate, calendar: calendar) { return candidate }
        }
        return nil
    }

    func executionID(
        cardID: UUID,
        occurrence: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        if kind == .once {
            return "\(cardID.uuidString):once:\(Int(occurrence.timeIntervalSince1970))"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return "\(cardID.uuidString):\(formatter.string(from: occurrence)):\(hour):\(minute)"
    }

    private func runs(on date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return switch kind {
        case .daily: true
        case .weekdays: (2...6).contains(weekday)
        case .weekly: weekdays.contains(weekday)
        case .once: false
        }
    }

    static func weekdayName(_ weekday: Int) -> String {
        switch weekday {
        case 1: "日"
        case 2: "一"
        case 3: "二"
        case 4: "三"
        case 5: "四"
        case 6: "五"
        case 7: "六"
        default: "?"
        }
    }
}

struct AgentCard: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var summary: String
    var instructions: String
    var category: AgentCategory
    var theme: AgentTheme
    var tools: [AgentTool]
    var schedule: String?
    var scheduleRule: AgentScheduleRule?
    var requiresApproval: Bool
    var isEnabled: Bool
    var runs: [AgentRun]

    init(
        id: UUID = UUID(),
        name: String,
        summary: String,
        instructions: String,
        category: AgentCategory,
        theme: AgentTheme,
        tools: [AgentTool],
        schedule: String? = nil,
        scheduleRule: AgentScheduleRule? = nil,
        requiresApproval: Bool = true,
        isEnabled: Bool = true,
        runs: [AgentRun] = []
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.instructions = instructions
        self.category = category
        self.theme = theme
        self.tools = tools
        self.schedule = schedule
        self.scheduleRule = scheduleRule
        self.requiresApproval = requiresApproval
        self.isEnabled = isEnabled
        self.runs = runs
    }

    var effectiveScheduleRule: AgentScheduleRule? {
        scheduleRule ?? AgentScheduleRule.legacy(schedule)
    }

    var scheduleDisplayText: String? {
        effectiveScheduleRule?.displayText ?? schedule
    }

    var nextScheduledRun: Date? {
        guard isEnabled else { return nil }
        return effectiveScheduleRule?.nextRun()
    }
}
