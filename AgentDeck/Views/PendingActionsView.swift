import SwiftUI

struct PendingActionsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AgentStore
    @State private var selectedAction: AgentPendingAction?
    @State private var actionToReject: AgentPendingAction?
    @State private var resultMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if store.pendingActions.isEmpty {
                    ContentUnavailableView(
                        "没有待确认操作",
                        systemImage: "checkmark.circle",
                        description: Text("Agent 请求修改系统数据时，会先出现在这里。")
                    )
                } else {
                    List {
                        Section {
                            ForEach(store.pendingActions) { item in
                                Button {
                                    selectedAction = item
                                } label: {
                                    pendingActionRow(item)
                                }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button("拒绝", systemImage: "xmark") {
                                        actionToReject = item
                                    }
                                    .tint(.red)
                                }
                            }
                        } header: {
                            Text("等待你决定")
                        } footer: {
                            Text("日历和提醒事项不会在后台静默写入。点按操作可检查内容和修改时间。")
                        }
                    }
                }
            }
            .navigationTitle("待确认")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(item: $selectedAction) { item in
                PendingActionApprovalView(item: item) { message in
                    resultMessage = message
                }
                .environmentObject(store)
            }
            .confirmationDialog(
                "拒绝这个操作？",
                isPresented: Binding(
                    get: { actionToReject != nil },
                    set: { if !$0 { actionToReject = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("拒绝操作", role: .destructive) {
                    if let item = actionToReject {
                        store.rejectPendingAction(item)
                        resultMessage = "已拒绝“\(item.action)”操作。"
                    }
                    actionToReject = nil
                }
                Button("取消", role: .cancel) { actionToReject = nil }
            } message: {
                Text("拒绝后不会修改系统数据，并会记录在运行时间线中。")
            }
            .alert(
                "操作结果",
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

    private func pendingActionRow(_ item: AgentPendingAction) -> some View {
        HStack(spacing: 14) {
            Image(systemName: item.tool?.systemImage ?? "hand.raised.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 42, height: 42)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.action)
                    .font(.headline)
                Text(item.request.previewText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(item.cardName)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Text(item.runDate, format: .dateTime.month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.action)，来自 \(item.cardName)，\(item.request.riskLevel.title)。\(item.request.previewText)")
        .accessibilityHint("打开并检查操作内容")
    }
}

struct PendingActionApprovalView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AgentStore

    let item: AgentPendingAction
    let onFinished: (String) -> Void

    @State private var scheduledDate = Date.now.addingTimeInterval(60 * 60)
    @State private var editedParameters: [String: String] = [:]
    @State private var isExecuting = false
    @State private var isShowingRejectConfirmation = false
    @State private var validationMessage: String?

    private var supportsDateEditing: Bool {
        item.request.toolType == "calendar.create_event" || item.request.toolType == "reminder.create"
    }

    private var definition: ToolDefinition? {
        ToolRegistry.shared.definition(for: item.request)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("操作") {
                    Label(item.action, systemImage: item.tool?.systemImage ?? "hand.raised.fill")
                    LabeledContent("Agent", value: item.cardName)
                    LabeledContent("风险", value: item.request.riskLevel.title)
                    if let definition {
                        LabeledContent("权限范围", value: definition.permissionScope)
                    }
                    Text(item.request.previewText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if supportsDateEditing {
                    Section("执行时间") {
                        DatePicker(
                            item.action == AgentTool.calendar.name ? "开始时间" : "提醒时间",
                            selection: $scheduledDate,
                            in: Date.now...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                    }
                }

                Section {
                    if let definition {
                        ForEach(definition.parameters, id: \.key) { parameter in
                            if parameter.key != "startDate" && parameter.key != "dueDate" {
                                parameterRow(parameter)
                            }
                        }
                    } else {
                        Text("此工具没有注册定义，已禁止执行。")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("将要写入的参数")
                } footer: {
                    Text("只有标记为可编辑的字段可以修改；工具类型、目标权限和幂等键不能由模型或用户在执行时扩大。")
                }

                Section("请求信息") {
                    LabeledContent("创建时间") {
                        Text(item.request.createdAt, format: .dateTime.month().day().hour().minute())
                    }
                    LabeledContent("请求编号", value: String(item.request.id.uuidString.prefix(8)))
                    LabeledContent("防重复键", value: String(item.request.idempotencyKey.prefix(12)))
                }

                if let validationMessage {
                    Section {
                        Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        Task { await approve() }
                    } label: {
                        HStack {
                            Spacer()
                            if isExecuting {
                                ProgressView()
                            } else {
                                Label("确认执行", systemImage: "checkmark.circle.fill")
                            }
                            Spacer()
                        }
                    }
                    .disabled(isExecuting)

                    Button("拒绝操作", systemImage: "xmark.circle", role: .destructive) {
                        isShowingRejectConfirmation = true
                    }
                    .disabled(isExecuting)
                }
            }
            .navigationTitle("确认操作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                editedParameters = item.request.parameters
                let dateKey = item.request.toolType == "calendar.create_event" ? "startDate" : "dueDate"
                if supportsDateEditing,
                   let dateValue = item.request.parameters[dateKey],
                   let parsed = ISO8601DateFormatter().date(from: dateValue) {
                    scheduledDate = max(parsed, .now)
                } else if let card = store.card(with: item.cardID) {
                    scheduledDate = AgentToolExecutor.suggestedDate(
                        card: card,
                        input: item.input
                    )
                }
            }
            .confirmationDialog(
                "拒绝这个操作？",
                isPresented: $isShowingRejectConfirmation,
                titleVisibility: .visible
            ) {
                Button("拒绝操作", role: .destructive) {
                    store.rejectPendingAction(item)
                    onFinished("已拒绝“\(item.action)”操作。")
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func parameterRow(_ parameter: ToolParameterDefinition) -> some View {
        let value = editedParameters[parameter.key] ?? ""
        if parameter.editable && item.request.editableParameters.contains(parameter.key) {
            TextField(parameter.title, text: parameterBinding(parameter.key), axis: .vertical)
                .lineLimit(1...6)
        } else {
            LabeledContent(parameter.title) {
                Text(value.isEmpty ? "—" : value)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(5)
                    .textSelection(.enabled)
            }
        }
    }

    private func parameterBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { editedParameters[key] ?? "" },
            set: { editedParameters[key] = $0 }
        )
    }

    @MainActor
    private func approve() async {
        guard
            !isExecuting,
            let card = store.card(with: item.cardID),
            let run = card.runs.first(where: { $0.id == item.runID })
        else { return }

        isExecuting = true
        var edits = editedParameters.filter { item.request.editableParameters.contains($0.key) }
        if supportsDateEditing {
            let dateKey = item.request.toolType == "calendar.create_event" ? "startDate" : "dueDate"
            edits[dateKey] = ISO8601DateFormatter().string(from: scheduledDate)
        }
        let validatedRequest: ToolRequest
        do {
            validatedRequest = try ToolRegistry.shared.applyingEdits(edits, to: item.request)
        } catch {
            validationMessage = error.localizedDescription
            isExecuting = false
            return
        }
        let execution = await AgentToolExecutor.shared.execute(
            requests: [validatedRequest],
            card: card,
            input: item.input,
            result: item.result,
            scheduledDate: supportsDateEditing ? scheduledDate : nil
        )
        let remainingActions = run.effectiveToolRequests
            .filter { !execution.completedRequestKeys.contains($0.idempotencyKey) }
            .map(\.action)
        let updatedRun = run.applyingToolExecution(
            artifacts: execution.artifacts,
            completedActions: execution.completedActions,
            remainingActions: remainingActions,
            failedActions: execution.failedActions,
            completedRequestKeys: execution.completedRequestKeys,
            failedRequestKeys: execution.failedRequestKeys
        )
        store.updateRun(updatedRun, for: item.cardID)
        isExecuting = false
        onFinished(execution.messages.joined(separator: " "))
        dismiss()
    }
}
