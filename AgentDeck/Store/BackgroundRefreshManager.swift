import BackgroundTasks
import Foundation

final class BackgroundRefreshManager {
    static let shared = BackgroundRefreshManager()
    static let identifier = "com.agentdeck.app.refresh"

    private weak var store: AgentStore?
    private weak var accountStore: CloudAccountStore?

    private init() {}

    func register() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.identifier,
            using: nil
        ) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handle(refreshTask)
        }
    }

    @MainActor
    func configure(store: AgentStore, accountStore: CloudAccountStore) {
        self.store = store
        self.accountStore = accountStore
        scheduleNextRefresh()
    }

    func scheduleNextRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handle(_ task: BGAppRefreshTask) {
        scheduleNextRefresh()
        let work = Task { @MainActor [weak self] in
            guard let self, let store, let accountStore else { return false }
            await accountStore.sync(store: store)
            await runDueAgents(in: store)
            return true
        }

        task.expirationHandler = { work.cancel() }
        Task {
            task.setTaskCompleted(success: await work.value)
        }
    }

    @MainActor
    private func runDueAgents(in store: AgentStore) async {
        let now = Date()
        for card in store.cards where card.isEnabled && !card.requiresApproval {
            guard
                let rule = card.effectiveScheduleRule,
                let scheduledDate = rule.mostRecentRun(onOrBefore: now)
            else { continue }

            let executionID = rule.executionID(cardID: card.id, occurrence: scheduledDate)
            guard !card.runs.contains(where: { $0.scheduledExecutionID == executionID }) else { continue }
            if rule.missedRunPolicy == .skip,
               now.timeIntervalSince(scheduledDate) > 15 * 60 {
                continue
            }

            let startedAt = Date()
            do {
                let response = try await AgentAPIClient.shared.run(
                    card: card,
                    memories: store.memories(for: card.id)
                )
                var savedRun = AgentRun(
                    input: card.summary,
                    summary: "后台定时任务已完成",
                    result: response.result,
                    sources: response.sources,
                    pendingActions: response.pendingActions,
                    toolRequests: response.toolRequests,
                    usedTools: response.usedTools,
                    totalTokens: response.usage?.totalTokens,
                    steps: Self.timelineSteps(for: response),
                    durationSeconds: Date().timeIntervalSince(startedAt),
                    scheduledExecutionID: executionID
                )
                if !response.pendingActions.isEmpty {
                    let requests = savedRun.effectiveToolRequests
                    let automaticallyExecutable = requests.filter { request in
                        guard let definition = ToolRegistry.shared.definition(for: request) else {
                            return false
                        }
                        return definition.allowsBackgroundExecution
                    }
                    let requiresForegroundApproval = requests.filter { request in
                        !automaticallyExecutable.contains(request)
                    }
                    let execution = await AgentToolExecutor.shared.execute(
                        requests: automaticallyExecutable,
                        card: card,
                        input: card.summary,
                        result: response.result
                    )
                    savedRun = savedRun.applyingToolExecution(
                        artifacts: execution.artifacts,
                        completedActions: execution.completedActions,
                        remainingActions: execution.failedActions + requiresForegroundApproval.map(\.action),
                        failedActions: execution.failedActions,
                        completedRequestKeys: execution.completedRequestKeys,
                        failedRequestKeys: execution.failedRequestKeys
                    )
                }
                store.recordRun(savedRun, for: card.id)
            } catch {
                store.recordRun(
                    AgentRun(
                        input: card.summary,
                        summary: "后台定时任务失败",
                        durationSeconds: Date().timeIntervalSince(startedAt),
                        scheduledExecutionID: executionID,
                        succeeded: false,
                        errorMessage: error.localizedDescription
                    ),
                    for: card.id
                )
            }
            if rule.kind == .once {
                store.clearSchedule(for: card.id)
            }
        }
        if let accountStore = self.accountStore {
            await accountStore.sync(store: store)
        }
    }

    private static func timelineSteps(for response: AgentRunResponse) -> [AgentRunStep] {
        [
            AgentRunStep(
                title: "理解任务",
                detail: "已读取卡片设置",
                status: .completed
            ),
            AgentRunStep(
                title: "模型生成",
                detail: "已生成任务结果",
                status: .completed
            )
        ] + response.pendingActions.map { action in
            AgentRunStep(
                title: action,
                detail: action == AgentTool.calendar.name || action == AgentTool.reminders.name
                    ? "等待你在 App 内确认"
                    : "准备在设备上执行",
                actionName: action,
                status: .pending
            )
        }
    }
}
