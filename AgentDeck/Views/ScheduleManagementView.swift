import SwiftUI

struct ScheduleManagementView: View {
    @EnvironmentObject private var store: AgentStore
    let cards: [AgentCard]

    @State private var editingCard: AgentCard?
    @State private var runningIDs: Set<UUID> = []
    @State private var resultMessage: String?

    var body: some View {
        Group {
            if cards.isEmpty {
                ContentUnavailableView(
                    "还没有定时任务",
                    systemImage: "calendar.badge.plus",
                    description: Text("编辑一张 Agent 卡片，为它选择每天、工作日、每周或一次性运行。")
                )
                .frame(minHeight: 360)
            } else {
                LazyVStack(spacing: 14) {
                    ForEach(cards) { card in
                        scheduleRow(card)
                    }
                }
                .padding(.bottom, 32)
            }
        }
        .sheet(item: $editingCard) { card in
            AgentEditView(card: card) { updated in
                store.update(updated)
            }
        }
        .alert(
            "定时任务",
            isPresented: Binding(
                get: { resultMessage != nil },
                set: { if !$0 { resultMessage = nil } }
            )
        ) {
            Button("好") { resultMessage = nil }
        } message: {
            Text(resultMessage ?? "")
        }
    }

    private func scheduleRow(_ card: AgentCard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: card.id) {
                HStack(spacing: 12) {
                    Image(systemName: card.isEnabled ? "alarm.fill" : "pause.circle.fill")
                        .font(.title3)
                        .foregroundStyle(card.isEnabled ? .green : .secondary)
                        .frame(width: 40, height: 40)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(card.scheduleDisplayText ?? "未设置时间")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            if card.isEnabled, let nextRun = card.nextScheduledRun {
                Label {
                    Text("下次运行：") + Text(nextRun, format: .dateTime.month().day().weekday().hour().minute())
                } icon: {
                    Image(systemName: "clock")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                Label("已暂停，不会自动运行", systemImage: "pause.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button(card.isEnabled ? "暂停" : "恢复", systemImage: card.isEnabled ? "pause" : "play") {
                    store.toggleEnabled(for: card.id)
                }
                .buttonStyle(.bordered)

                Button("修改", systemImage: "slider.horizontal.3") {
                    editingCard = card
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    Task { await runNow(card) }
                } label: {
                    if runningIDs.contains(card.id) {
                        ProgressView()
                    } else {
                        Label("立即运行", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!card.isEnabled || runningIDs.contains(card.id))
            }
            .font(.subheadline.weight(.medium))
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @MainActor
    private func runNow(_ card: AgentCard) async {
        guard !runningIDs.contains(card.id) else { return }
        if card.requiresApproval {
            resultMessage = "这张卡片要求运行前确认，请进入卡片详情后手动运行。"
            return
        }

        runningIDs.insert(card.id)
        let startedAt = Date()
        do {
            let response = try await AgentAPIClient.shared.run(
                card: card,
                memories: store.memories(for: card.id)
            )
            let steps = [
                AgentRunStep(title: "理解任务", detail: "已读取卡片设置", status: .completed),
                AgentRunStep(title: "模型生成", detail: "结果已生成", status: .completed),
                AgentRunStep(title: "保存结果", detail: "运行记录已保存", status: .completed)
            ] + response.pendingActions.map {
                AgentRunStep(title: $0, detail: "等待你的确认", actionName: $0, status: .pending)
            }
            store.recordRun(
                AgentRun(
                    input: card.summary,
                    summary: "从定时任务中心立即运行",
                    result: response.result,
                    sources: response.sources,
                    pendingActions: response.pendingActions,
                    toolRequests: response.toolRequests,
                    usedTools: response.usedTools,
                    totalTokens: response.usage?.totalTokens,
                    steps: steps,
                    durationSeconds: Date().timeIntervalSince(startedAt)
                ),
                for: card.id
            )
            resultMessage = response.pendingActions.isEmpty
                ? "“\(card.name)”已运行完成。"
                : "运行完成，设备操作已加入待确认中心。"
        } catch {
            store.recordRun(
                AgentRun(
                    input: card.summary,
                    summary: "立即运行失败",
                    durationSeconds: Date().timeIntervalSince(startedAt),
                    succeeded: false,
                    errorMessage: error.localizedDescription
                ),
                for: card.id
            )
            resultMessage = "运行失败：\(error.localizedDescription)"
        }
        runningIDs.remove(card.id)
    }
}
