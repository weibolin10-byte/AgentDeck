import SwiftUI

struct AgentRunDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AgentStore

    let cardID: UUID
    let run: AgentRun
    @State private var selectedPendingAction: AgentPendingAction?
    @State private var isRetrying = false
    @State private var resultMessage: String?

    private var displayedRun: AgentRun {
        store.card(with: cardID)?.runs.first(where: { $0.id == run.id }) ?? run
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statusHeader

                    if let steps = displayedRun.steps, !steps.isEmpty {
                        AgentTimelineView(steps: steps)
                    }

                    if let input = displayedRun.input, !input.isEmpty {
                        contentSection("任务输入", text: input)
                    }

                    if let result = displayedRun.result, !result.isEmpty {
                        contentSection("完整结果", text: result)
                    }

                    if let error = displayedRun.errorMessage {
                        contentSection("失败原因", text: error)
                    }

                    if let diagnostic = diagnostic {
                        diagnosticSection(diagnostic)
                    }

                    if !pendingItems.isEmpty {
                        pendingActionsSection
                    }

                    if let completed = displayedRun.completedActions, !completed.isEmpty {
                        Label(
                            "已执行：\(completed.joined(separator: "、"))",
                            systemImage: "checkmark.circle.fill"
                        )
                        .foregroundStyle(.green)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }

                    if let artifacts = displayedRun.artifacts, !artifacts.isEmpty {
                        artifactsSection(artifacts)
                    }

                    if let sources = displayedRun.sources, !sources.isEmpty {
                        sourcesSection(sources)
                    }

                    if !displayedRun.succeeded {
                        retrySection
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("运行详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭", systemImage: "xmark") {
                        dismiss()
                    }
                    .labelStyle(.iconOnly)
                }
            }
            .sheet(item: $selectedPendingAction) { item in
                PendingActionApprovalView(item: item) { message in
                    resultMessage = message
                }
                .environmentObject(store)
            }
            .alert(
                "运行结果",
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
    }

    private var statusHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: displayedRun.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.title2)
                .foregroundStyle(displayedRun.succeeded ? .green : .red)

            VStack(alignment: .leading, spacing: 3) {
                Text(displayedRun.succeeded ? "运行完成" : "运行失败")
                    .font(.headline)
                Text(displayedRun.date, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                if let duration = displayedRun.durationSeconds {
                    Text(durationText(duration))
                        .font(.caption.weight(.medium))
                }
                if let totalTokens = displayedRun.totalTokens {
                    Text("\(totalTokens) tokens")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var pendingItems: [AgentPendingAction] {
        store.pendingActions.filter { $0.cardID == cardID && $0.runID == run.id }
    }

    private var pendingActionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("等待你的确认", systemImage: "hand.raised.fill")
                .font(.headline)
                .foregroundStyle(.orange)

            ForEach(pendingItems) { item in
                Button {
                    selectedPendingAction = item
                } label: {
                    HStack {
                        Label(item.action, systemImage: item.tool?.systemImage ?? "gearshape")
                        Spacer()
                        Text("处理")
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var retrySection: some View {
        Button {
            Task { await retryRun() }
        } label: {
            HStack {
                Spacer()
                if isRetrying {
                    ProgressView()
                } else {
                    Label("重新运行任务", systemImage: "arrow.clockwise")
                }
                Spacer()
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isRetrying)
    }

    private func diagnosticSection(_ diagnostic: RunDiagnostic) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(diagnostic.title, systemImage: diagnostic.systemImage)
                .font(.headline)
                .foregroundStyle(diagnostic.color)
            Text(diagnostic.guidance)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var diagnostic: RunDiagnostic? {
        if displayedRun.steps?.contains(where: { $0.status == .failed && $0.actionName != nil }) == true {
            return .tool
        }
        guard !displayedRun.succeeded else { return nil }
        let message = (displayedRun.errorMessage ?? "").lowercased()
        if message.contains("权限") || message.contains("denied") || message.contains("授权") {
            return .permission
        }
        if message.contains("network") || message.contains("连接") || message.contains("offline")
            || message.contains("timed out") || message.contains("无法联网") {
            return .network
        }
        if message.contains("模型") || message.contains("qwen") || message.contains("千问")
            || message.contains("api") || message.contains("429") {
            return .model
        }
        return .unknown
    }

    private func durationText(_ seconds: Double) -> String {
        if seconds < 1 { return "< 1 秒" }
        if seconds < 60 { return "\(Int(seconds.rounded())) 秒" }
        return "\(Int(seconds) / 60) 分 \(Int(seconds) % 60) 秒"
    }

    @MainActor
    private func retryRun() async {
        guard !isRetrying, let card = store.card(with: cardID) else { return }
        isRetrying = true
        let startedAt = Date()
        let input = displayedRun.input ?? card.summary

        do {
            let response = try await AgentAPIClient.shared.run(
                card: card,
                input: input,
                memories: store.memories(for: card.id)
            )
            let steps = retryTimeline(
                usedTools: response.usedTools,
                pendingActions: response.pendingActions
            )
            let summary = response.result.replacingOccurrences(of: "\n", with: " ").prefix(60)
            store.recordRun(
                AgentRun(
                    input: input,
                    summary: String(summary),
                    result: response.result,
                    sources: response.sources,
                    pendingActions: response.pendingActions,
                    toolRequests: response.toolRequests,
                    usedTools: response.usedTools,
                    totalTokens: response.usage?.totalTokens,
                    steps: steps,
                    durationSeconds: Date().timeIntervalSince(startedAt)
                ),
                for: cardID
            )
            resultMessage = response.pendingActions.isEmpty
                ? "重新运行成功，新结果已保存到运行记录。"
                : "重新运行成功，新操作已加入待确认中心。"
        } catch {
            store.recordRun(
                AgentRun(
                    input: input,
                    summary: "重新运行失败",
                    steps: [
                        AgentRunStep(
                            title: "重新运行",
                            detail: error.localizedDescription,
                            status: .failed
                        )
                    ],
                    durationSeconds: Date().timeIntervalSince(startedAt),
                    succeeded: false,
                    errorMessage: error.localizedDescription
                ),
                for: cardID
            )
            resultMessage = "重新运行失败：\(error.localizedDescription)"
        }
        isRetrying = false
    }

    private func retryTimeline(usedTools: [String], pendingActions: [String]) -> [AgentRunStep] {
        var steps = [
            AgentRunStep(title: "理解任务", detail: "已读取原始输入", status: .completed),
            AgentRunStep(title: "千问处理", detail: "模型结果已生成", status: .completed),
            AgentRunStep(title: "保存结果", detail: "新运行记录已保存", status: .completed)
        ]
        if usedTools.contains(AgentTool.webSearch.name) {
            steps.insert(
                AgentRunStep(title: "网页搜索", detail: "已搜索并整理公开网页", status: .completed),
                at: 1
            )
        }
        steps.append(contentsOf: pendingActions.map {
            AgentRunStep(
                title: $0,
                detail: "等待你的确认",
                actionName: $0,
                status: .pending
            )
        })
        return steps
    }

    private func contentSection(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            Text(text)
                .font(.body)
                .textSelection(.enabled)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func sourcesSection(_ sources: [AgentResultSource]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("来源")
                .font(.headline)

            ForEach(sources) { source in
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
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func artifactsSection(_ artifacts: [AgentArtifact]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("生成的文件")
                .font(.headline)

            ForEach(artifacts) { artifact in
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
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private enum RunDiagnostic {
    case network
    case model
    case permission
    case tool
    case unknown

    var title: String {
        switch self {
        case .network: "网络连接异常"
        case .model: "模型服务异常"
        case .permission: "系统权限不足"
        case .tool: "设备工具执行失败"
        case .unknown: "运行出现异常"
        }
    }

    var systemImage: String {
        switch self {
        case .network: "wifi.exclamationmark"
        case .model: "brain.head.profile"
        case .permission: "lock.trianglebadge.exclamationmark"
        case .tool: "wrench.and.screwdriver.fill"
        case .unknown: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .permission: .orange
        default: .red
        }
    }

    var guidance: String {
        switch self {
        case .network:
            "请确认 iPhone 与 Mac 在同一网络，并检查本地 Agent 服务是否正在运行。"
        case .model:
            "请检查千问服务配置、账户额度或稍后重试。原始输入仍然保留。"
        case .permission:
            "请前往账户中的工具权限中心开启对应权限，然后重新处理该操作。"
        case .tool:
            "模型结果已经保存。你可以在上方待确认区域单独重试失败的设备操作。"
        case .unknown:
            "可以直接重新运行；如果问题持续出现，请查看失败原因中的详细信息。"
        }
    }
}
