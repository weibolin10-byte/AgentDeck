import SwiftUI

struct AgentDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AgentStore

    let agentID: UUID

    @State private var taskInput = ""
    @State private var showApproval = false
    @State private var runError = ""
    @State private var showRunError = false
    @State private var isEditing = false
    @State private var showDeleteConfirmation = false
    @State private var selectedRun: AgentRun?

    private var card: AgentCard? {
        store.card(with: agentID)
    }

    private var session: AgentRunSession? { store.runSession(for: agentID) }
    private var isRunning: Bool { session?.isRunning == true }
    private var runStep: String? { isRunning ? session?.progress : nil }
    private var latestResult: String? { session?.result }
    private var latestSources: [AgentResultSource] { session?.sources ?? [] }
    private var pendingActions: [String] { session?.pendingActions ?? [] }
    private var latestUsage: AgentUsage? { session?.usage }
    private var latestArtifacts: [AgentArtifact] { session?.artifacts ?? [] }
    private var timelineSteps: [AgentRunStep] { session?.timeline ?? [] }
    private var toolExecutionMessage: String? { session?.toolMessage }

    var body: some View {
        Group {
            if let card {
                ScrollView {
                    VStack(spacing: 22) {
                        hero(card)
                        runPanel(card)
                        if !timelineSteps.isEmpty {
                            AgentTimelineView(steps: timelineSteps)
                        }
                        if let latestResult {
                            resultPanel(latestResult)
                        }
                        configuration(card)
                        history(card)
                    }
                    .padding()
                }
                .background(Color(.systemGroupedBackground))
                .navigationTitle(card.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        agentMenu(card)
                    }
                }
                .confirmationDialog(
                    "允许这个 Agent 开始执行？",
                    isPresented: $showApproval,
                    titleVisibility: .visible
                ) {
                    Button("允许本次运行") {
                        Task { await run(card) }
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("它将使用：\(card.tools.map(\.name).joined(separator: "、"))")
                }
                .alert("删除这张 Agent 卡片？", isPresented: $showDeleteConfirmation) {
                    Button("删除", role: .destructive) {
                        store.delete(card.id)
                        dismiss()
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("卡片及其本地运行记录会被删除。")
                }
                .alert("运行失败", isPresented: $showRunError) {
                    Button("好", role: .cancel) {}
                } message: {
                    Text(runError)
                }
                .sheet(isPresented: $isEditing) {
                    AgentEditView(card: card) { updated in
                        store.update(updated)
                    }
                }
                .sheet(item: $selectedRun) { run in
                    AgentRunDetailView(cardID: agentID, run: run)
                }
            } else {
                ContentUnavailableView("找不到 Agent", systemImage: "questionmark.folder")
            }
        }
    }

    private func agentMenu(_ card: AgentCard) -> some View {
        Menu {
            Button("编辑", systemImage: "slider.horizontal.3") {
                isEditing = true
            }

            Button("复制卡片", systemImage: "doc.on.doc") {
                store.duplicate(card.id)
            }

            Button {
                store.toggleEnabled(for: card.id)
            } label: {
                Label(
                    card.isEnabled ? "暂停 Agent" : "启用 Agent",
                    systemImage: card.isEnabled ? "pause.circle" : "play.circle"
                )
            }

            Divider()

            Button("删除卡片", systemImage: "trash", role: .destructive) {
                showDeleteConfirmation = true
            }
        } label: {
            Image(systemName: "ellipsis")
        }
    }

    private func hero(_ card: AgentCard) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                Image(systemName: card.category.systemImage)
                    .font(.title2)
                Spacer()
                Text(card.isEnabled ? "ACTIVE" : "PAUSED")
                    .font(.caption2.weight(.bold))
                    .tracking(1.2)
            }

            Text(card.name)
                .font(.system(size: 38, weight: .regular))
                .fontWidth(.expanded)
                .minimumScaleFactor(0.75)

            Text(card.summary)
                .font(.body)
                .foregroundStyle(card.theme.foregroundColor.opacity(0.72))

            HStack(spacing: 10) {
                detailPill(card.category.rawValue, card: card)
                detailPill("\(card.tools.count) tools", card: card)
                if let schedule = card.scheduleDisplayText {
                    detailPill(schedule, card: card)
                }
            }
        }
        .foregroundStyle(card.theme.foregroundColor)
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card.theme.color)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private func runPanel(_ card: AgentCard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("这次要它做什么？")
                .font(.title3.weight(.semibold))

            TextEditor(text: $taskInput)
                .frame(minHeight: 96)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if taskInput.isEmpty {
                        Text("输入本次任务；留空则运行卡片的默认任务。")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 17)
                            .padding(.vertical, 20)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                Button("填入默认任务", systemImage: "arrow.down.doc") {
                    taskInput = card.summary
                }
                .buttonStyle(.bordered)

                if !taskInput.isEmpty {
                    Button("清空", systemImage: "xmark.circle") {
                        taskInput = ""
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("清空任务输入")
                }
            }

            if let runStep {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(runStep)
                        .font(.headline)
                    Spacer()
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Button {
                if card.requiresApproval {
                    showApproval = true
                } else {
                    Task { await run(card) }
                }
            } label: {
                Label(
                    isRunning ? "正在运行" : "运行 Agent",
                    systemImage: isRunning ? "waveform" : "play.fill"
                )
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isRunning || !card.isEnabled)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func configuration(_ card: AgentCard) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("工作设定")
                .font(.title3.weight(.semibold))

            Text(card.instructions)
                .font(.body)
                .foregroundStyle(.secondary)

            if let rule = card.effectiveScheduleRule {
                Divider()
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rule.displayText)
                            .font(.headline)
                        if let nextRun = card.nextScheduledRun {
                            Text("下次运行：") + Text(
                                nextRun,
                                format: .dateTime.month().day().weekday().hour().minute()
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            Text(card.isEnabled ? "没有后续运行" : "已暂停")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("错过后：\(rule.missedRunPolicy.title)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "calendar.badge.clock")
                        .frame(width: 28)
                }
            }

            Divider()

            ForEach(card.tools) { tool in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.name)
                            .font(.headline)
                        Text(tool.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: tool.systemImage)
                        .frame(width: 28)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func resultPanel(_ result: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("本次结果")
                    .font(.title3.weight(.semibold))
                Spacer()
                if let latestUsage {
                    Text("\(latestUsage.totalTokens) tokens")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(result)
                .font(.body)
                .textSelection(.enabled)

            if !pendingActions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label(
                        "等待确认：\(pendingActions.joined(separator: "、"))",
                        systemImage: "hand.raised.fill"
                    )
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.orange)

                    Label("请返回首页，在待确认中心逐项检查真实参数。", systemImage: "list.bullet.clipboard")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let toolExecutionMessage {
                Label(toolExecutionMessage, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            }

            if !latestArtifacts.isEmpty {
                Divider()
                Text("生成的文件")
                    .font(.headline)
                ForEach(latestArtifacts) { artifact in
                    ShareLink(item: artifact.fileURL) {
                        HStack {
                            Label(artifact.name, systemImage: "doc.text")
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }

            if !latestSources.isEmpty {
                Divider()
                Text("来源")
                    .font(.headline)
                ForEach(latestSources) { source in
                    if let url = URL(string: source.url) {
                        Link(destination: url) {
                            HStack {
                                Text(source.title)
                                    .lineLimit(2)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                        }
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func history(_ card: AgentCard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("最近运行")
                .font(.title3.weight(.semibold))

            if card.runs.isEmpty {
                Text("还没有运行记录")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ForEach(card.runs.prefix(10)) { run in
                    Button {
                        selectedRun = run
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: run.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(run.succeeded ? .green : .red)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(run.summary)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                Text(run.date, format: .dateTime.month().day().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if run.id != card.runs.prefix(10).last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func detailPill(_ title: String, card: AgentCard) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .overlay {
                Capsule()
                    .stroke(card.theme.foregroundColor.opacity(0.35), lineWidth: 1)
            }
    }

    private func run(_ card: AgentCard) async {
        guard !isRunning else { return }
        await store.runAgent(card: card, input: taskInput)
        if let message = store.runSession(for: card.id)?.errorMessage {
            runError = message
            showRunError = true
        }
    }
}
