import SwiftUI
import UIKit

private struct AgentCreationTemplate: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let prompt: String
    let systemImage: String
    let theme: AgentTheme

    static let all: [AgentCreationTemplate] = [
        .init(id: "morning-brief", title: "每日早报", subtitle: "搜索、筛选并总结", prompt: "每天早上搜索我关注领域的最新消息，筛选最重要的 5 条并生成中文摘要。", systemImage: "sunrise.fill", theme: .acid),
        .init(id: "meeting-prep", title: "会议准备", subtitle: "议题、资料与问题", prompt: "根据会议主题整理背景资料、关键议题、需要确认的问题和会议准备清单。", systemImage: "person.2.fill", theme: .lavender),
        .init(id: "podcast", title: "播客文稿", subtitle: "从主题到口播稿", prompt: "围绕我输入的主题研究资料，生成播客提纲和自然口语化的完整中文文稿。", systemImage: "mic.fill", theme: .cobalt),
        .init(id: "schedule", title: "日程整理", subtitle: "整理事项与时间", prompt: "整理我输入的事项，识别日期和优先级，生成清晰的日程安排；写入日历前先询问我。", systemImage: "calendar", theme: .coral),
        .init(id: "learning", title: "学习计划", subtitle: "目标拆解与复习", prompt: "把我的学习目标拆成可执行的阶段计划，安排每周任务、复习节点和进度回顾。", systemImage: "graduationcap.fill", theme: .mint),
        .init(id: "blank", title: "自定义", subtitle: "从空白开始", prompt: "", systemImage: "plus", theme: .ink)
    ]
}

private struct PersistedAgentDraft: Codable {
    let step: Int
    let selectedTemplateID: String?
    let request: String
    let name: String
    let summary: String
    let instructions: String
    let category: AgentCategory
    let theme: AgentTheme
    let tools: [AgentTool]
    let scheduleRule: AgentScheduleRule?
    let requiresApproval: Bool
    let savedAt: Date
}

private enum TrialState: Equatable {
    case notStarted
    case running
    case succeeded
    case failed(String)
}

struct CreateAgentView: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (AgentCard) -> Void

    @StateObject private var permissions = ToolPermissionManager()
    @State private var step = 0
    @State private var selectedTemplateID: String?
    @State private var request = ""
    @State private var name = ""
    @State private var summary = ""
    @State private var instructions = ""
    @State private var category = AgentCategory.research
    @State private var theme = AgentTheme.lavender
    @State private var selectedTools: Set<AgentTool> = [.webSearch, .summarize]
    @State private var scheduleRule: AgentScheduleRule?
    @State private var requiresApproval = true
    @State private var isGenerating = false
    @State private var generationError = ""
    @State private var showGenerationError = false
    @State private var recoverableDraft: PersistedAgentDraft?
    @State private var trialState = TrialState.notStarted
    @State private var trialResponse: AgentRunResponse?
    @State private var trialStartedAt: Date?
    @State private var trialDuration: Double?

    private static let persistedDraftKey = "agent.creation.draft.v1"

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case 0: describeStep
                case 1: identityStep
                case 2: toolsStep
                default: previewStep
                }
            }
            .navigationTitle(stepTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom) { bottomActions }
        }
        .interactiveDismissDisabled(step > 0)
        .alert("无法生成草稿", isPresented: $showGenerationError) {
            Button("重试") { Task { await generateRemoteDraft() } }
            Button("使用本地草稿") {
                generateLocalDraft()
                moveForward()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(generationError)
        }
        .task {
            await permissions.refresh()
            loadRecoverableDraft()
        }
        .onChange(of: selectedTemplateID) { draftDidChange() }
        .onChange(of: request) { draftDidChange() }
        .onChange(of: name) { draftDidChange() }
        .onChange(of: summary) { draftDidChange() }
        .onChange(of: instructions) { draftDidChange() }
        .onChange(of: category) { draftDidChange() }
        .onChange(of: theme) { draftDidChange() }
        .onChange(of: selectedTools) { draftDidChange() }
        .onChange(of: scheduleRule) { draftDidChange() }
        .onChange(of: requiresApproval) { draftDidChange() }
    }

    private var stepTitle: String {
        switch step {
        case 0: "描述 Agent"
        case 1: "确认草稿"
        case 2: "工具与权限"
        default: "创建前预览"
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .cancellationAction) {
            Button("关闭", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
            if step > 0 {
                Button("上一步", systemImage: "chevron.left") { moveBack() }
                    .labelStyle(.iconOnly)
            }
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 2) {
                Text(stepTitle).font(.headline)
                Text("\(step + 1) / 4")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var bottomActions: some View {
        VStack(spacing: 10) {
            if step == 3 {
                Button {
                    if trialState == .succeeded {
                        saveAfterSuccessfulTrial()
                    } else {
                        Task { await runTrial() }
                    }
                } label: {
                    Label(trialState == .succeeded ? "保存到我的卡包" : "开始试运行", systemImage: trialState == .succeeded ? "checkmark" : "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(trialState == .running || !validationMessages.isEmpty)

                if trialState == .succeeded {
                    Button("重新试运行") { Task { await runTrial() } }
                        .font(.subheadline.weight(.medium))
                } else if case .failed = trialState {
                    Text("试运行未通过，草稿仍保留，不会加入正式卡包。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button { Task { await advance() } } label: {
                    HStack {
                        if isGenerating { ProgressView().tint(.white) }
                        Text(primaryButtonTitle).font(.headline)
                        if !isGenerating { Image(systemName: "arrow.right") }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canAdvance || isGenerating)
            }
        }
        .padding()
        .background(.bar)
    }

    private var primaryButtonTitle: String {
        if isGenerating { return "正在生成…" }
        return switch step {
        case 0: "生成卡片草稿"
        case 1: "选择工具"
        default: "预览卡片"
        }
    }

    private var canAdvance: Bool {
        switch step {
        case 0: !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case 1: validationMessages.isEmpty
        default: true
        }
    }

    private var describeStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("从模板开始").font(.title2.weight(.semibold))
                    Text("选择一个接近的模板，或者直接描述你自己的 Agent。")
                        .foregroundStyle(.secondary)
                }

                if let draft = recoverableDraft {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("发现未完成草稿").font(.headline)
                            Text(draft.savedAt, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("继续编辑") { restore(draft) }
                            .buttonStyle(.borderedProminent)
                        Button("删除", role: .destructive) { clearPersistedDraft() }
                            .font(.caption)
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(AgentCreationTemplate.all) { template in
                            templateCard(template)
                        }
                    }
                }
                .contentMargins(.horizontal, 1, for: .scrollContent)

                VStack(alignment: .leading, spacing: 10) {
                    Text("它要替你完成什么？").font(.title3.weight(.semibold))
                    TextEditor(text: $request)
                        .font(.title3)
                        .scrollContentBackground(.hidden)
                        .padding()
                        .frame(minHeight: 170)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            if request.isEmpty {
                                Text("例如：每天早上搜索 AI 产品新闻，筛选最重要的 5 条并生成中文摘要。")
                                    .font(.title3)
                                    .foregroundStyle(.tertiary)
                                    .padding(22)
                                    .allowsHitTesting(false)
                            }
                        }
                }

                Label("卡片内容由千问生成，之后每一项都可以修改。", systemImage: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    private func templateCard(_ template: AgentCreationTemplate) -> some View {
        let isSelected = selectedTemplateID == template.id
        return Button {
            selectedTemplateID = template.id
            request = template.prompt
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: template.systemImage).font(.title2)
                Spacer()
                Text(template.title).font(.headline)
                Text(template.subtitle)
                    .font(.caption)
                    .foregroundStyle(template.theme.foregroundColor.opacity(0.7))
            }
            .foregroundStyle(template.theme.foregroundColor)
            .padding(18)
            .frame(width: 170, height: 152, alignment: .leading)
            .background(template.theme.color)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(isSelected ? Color.primary : .clear, lineWidth: 3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var identityStep: some View {
        Form {
            Section("卡片") {
                TextField("名称", text: $name)
                TextField("一句话介绍", text: $summary, axis: .vertical).lineLimit(2...4)
                Picker("类型", selection: $category) {
                    ForEach(AgentCategory.allCases) { item in
                        Label(item.rawValue, systemImage: item.systemImage).tag(item)
                    }
                }
            }
            Section("它会怎么做") {
                TextField("Agent 指令", text: $instructions, axis: .vertical).lineLimit(5...10)
            }
            if !validationMessages.isEmpty {
                Section {
                    ForEach(validationMessages, id: \.self) { message in
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("请先修正")
                }
            }
            Section("卡片颜色") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6)) {
                    ForEach(AgentTheme.allCases) { item in
                        Button { theme = item } label: {
                            Circle()
                                .fill(item.color)
                                .frame(width: 36, height: 36)
                                .overlay {
                                    if theme == item {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(item.foregroundColor)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.rawValue)
                        .accessibilityAddTraits(theme == item ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var toolsStep: some View {
        Form {
            Section {
                ForEach(AgentTool.available) { tool in
                    VStack(spacing: 10) {
                        Toggle(isOn: toolBinding(tool)) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.name)
                                    Text(tool.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: tool.systemImage)
                            }
                        }
                        if selectedTools.contains(tool), let state = permissionState(for: tool) {
                            permissionStatus(for: tool, state: state)
                        }
                    }
                    .padding(.vertical, 3)
                }
            } header: {
                Text("允许使用的工具")
            } footer: {
                Text("网页搜索由千问执行；文件保存在 App 内。日历和提醒事项即使获得系统权限，真正写入前仍会再次询问。")
            }

            ScheduleEditorSection(rule: $scheduleRule)

            Section("安全") {
                Toggle("执行敏感动作前询问我", isOn: $requiresApproval)
                    .disabled(hasSensitiveTools)
                if hasSensitiveTools {
                    Label("日历、提醒事项或快捷指令属于外部操作，确认已强制开启。", systemImage: "lock.shield.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func permissionStatus(for tool: AgentTool, state: ToolPermissionState) -> some View {
        HStack {
            Label(state.rawValue, systemImage: state.systemImage)
                .font(.caption)
                .foregroundStyle(state == .authorized ? .green : .secondary)
            Spacer()
            if state != .authorized {
                Button(state == .denied ? "前往设置" : "允许") {
                    Task { await requestPermission(for: tool, state: state) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }
        }
        .padding(.leading, 36)
    }

    private var previewStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                AgentCardView(card: draftCard).allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Agent 指令").font(.headline)
                    Text(instructions)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                VStack(alignment: .leading, spacing: 16) {
                    previewRow(title: "工具", value: selectedTools.isEmpty ? "不使用工具" : AgentTool.available.filter(selectedTools.contains).map(\.name).joined(separator: "、"), systemImage: "wrench.and.screwdriver")
                    Divider()
                    previewRow(title: "运行时间", value: scheduleRule?.displayText ?? "仅手动运行", systemImage: "clock")
                    Divider()
                    previewRow(title: "操作确认", value: requiresApproval ? "运行前询问" : "可自动运行", systemImage: requiresApproval ? "hand.raised.fill" : "bolt.fill")
                }
                .padding()
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                if !missingPermissionTools.isEmpty {
                    Label(
                        "尚未授权：\(missingPermissionTools.map(\.name).joined(separator: "、"))。可以继续试运行，真正使用时系统会再次提示。",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                trialPanel

                VStack(alignment: .leading, spacing: 8) {
                    Label("安全说明", systemImage: "lock.shield.fill").font(.headline)
                    Text("试运行只让模型生成结果，不会写入文件、日历或提醒事项。试运行成功并保存后，相关动作仍需在待确认中心由你批准。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .background(.blue.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    private func previewRow(title: String, value: String, systemImage: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.body.weight(.medium))
            }
        }
    }

    @ViewBuilder
    private var trialPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("临时试运行", systemImage: "play.circle.fill")
                    .font(.headline)
                Spacer()
                switch trialState {
                case .notStarted:
                    Text("尚未运行").foregroundStyle(.secondary)
                case .running:
                    ProgressView().controlSize(.small)
                case .succeeded:
                    Label("已通过", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed:
                    Label("未通过", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                }
            }
            .font(.caption.weight(.semibold))

            switch trialState {
            case .notStarted:
                Text("使用卡片默认任务测试模型输出。通过前不会写入正式卡包。")
                    .foregroundStyle(.secondary)
            case .running:
                Text("千问正在按照这张临时卡片的指令生成结果…")
                    .foregroundStyle(.secondary)
            case .succeeded:
                if let response = trialResponse {
                    Text(response.result)
                        .font(.subheadline)
                        .lineLimit(10)
                    if !response.pendingActions.isEmpty {
                        Label("检测到待确认动作：\(response.pendingActions.joined(separator: "、"))", systemImage: "hand.raised.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            case .failed(let message):
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var hasSensitiveTools: Bool {
        selectedTools.contains(.calendar)
            || selectedTools.contains(.reminders)
            || selectedTools.contains(.shortcuts)
    }

    private var missingPermissionTools: [AgentTool] {
        AgentTool.available.filter { tool in
            guard selectedTools.contains(tool), let state = permissionState(for: tool) else {
                return false
            }
            return state != .authorized
        }
    }

    private var validationMessages: [String] {
        var messages: [String] = []
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanName.isEmpty { messages.append("卡片名称不能为空") }
        if cleanName.count > 40 { messages.append("卡片名称不能超过 40 个字符") }
        if cleanSummary.isEmpty { messages.append("请补充一句话介绍") }
        if cleanInstructions.isEmpty { messages.append("Agent 指令不能为空") }
        if cleanInstructions.count > 4_000 { messages.append("Agent 指令不能超过 4000 个字符") }
        if scheduleRule?.kind == .once,
           let date = scheduleRule?.onceDate {
            if date <= .now { messages.append("一次性运行时间必须晚于当前时间") }
        } else if scheduleRule?.kind == .once {
            messages.append("请选择一次性运行时间")
        }
        if hasSensitiveTools && !requiresApproval {
            messages.append("敏感工具必须开启操作确认")
        }
        return messages
    }

    private var draftCard: AgentCard {
        AgentCard(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
            instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category,
            theme: theme,
            tools: AgentTool.available.filter(selectedTools.contains),
            schedule: scheduleRule?.legacyString,
            scheduleRule: scheduleRule,
            requiresApproval: requiresApproval
        )
    }

    private func toolBinding(_ tool: AgentTool) -> Binding<Bool> {
        Binding(
            get: { selectedTools.contains(tool) },
            set: { isSelected in
                if isSelected {
                    selectedTools.insert(tool)
                    if tool == .calendar || tool == .reminders || tool == .shortcuts {
                        requiresApproval = true
                    }
                } else {
                    selectedTools.remove(tool)
                }
            }
        )
    }

    private func permissionState(for tool: AgentTool) -> ToolPermissionState? {
        if tool == .notifications { return permissions.notifications }
        if tool == .calendar { return permissions.calendar }
        if tool == .reminders { return permissions.reminders }
        return nil
    }

    @MainActor
    private func requestPermission(for tool: AgentTool, state: ToolPermissionState) async {
        if state == .denied {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            await UIApplication.shared.open(url)
            return
        }
        if tool == .notifications { await permissions.requestNotifications() }
        if tool == .calendar { await permissions.requestCalendar() }
        if tool == .reminders { await permissions.requestReminders() }
    }

    private func advance() async {
        if step == 0 { await generateRemoteDraft() } else { moveForward() }
    }

    private func moveForward() {
        withAnimation(.snappy) { step = min(step + 1, 3) }
        persistDraft()
    }

    private func moveBack() {
        withAnimation(.snappy) { step = max(step - 1, 0) }
        persistDraft()
    }

    private func generateRemoteDraft() async {
        guard !isGenerating else { return }
        isGenerating = true
        defer { isGenerating = false }
        do {
            let draft = try await AgentAPIClient.shared.createDraft(for: request)
            apply(draft)
            moveForward()
        } catch {
            generationError = error.localizedDescription
            showGenerationError = true
        }
    }

    private func apply(_ draft: AgentDraftResponse) {
        name = draft.name
        summary = draft.summary
        instructions = draft.instructions
        category = AgentCategory(rawValue: draft.category) ?? .research
        theme = AgentTheme(rawValue: draft.theme) ?? .lavender
        selectedTools = Set(AgentTool.available.filter { draft.tools.contains($0.name) })
        requiresApproval = draft.requiresApproval || hasSensitiveTools
        scheduleRule = AgentScheduleRule.legacy(draft.schedule)
    }

    private func generateLocalDraft() {
        let normalized = request.lowercased()
        if normalized.contains("播客") || normalized.contains("内容") {
            name = normalized.contains("播客") ? "AI 播客生成" : "内容创作助手"
            category = .creation
            theme = .cobalt
            selectedTools = [.webSearch, .summarize, .files]
        } else if normalized.contains("回顾") || normalized.contains("项目") {
            name = "项目周回顾"
            category = .automation
            theme = .mint
            selectedTools = [.summarize, .files, .notifications]
        } else if normalized.contains("提醒") || normalized.contains("待办") {
            name = "智能提醒"
            category = .automation
            theme = .lavender
            selectedTools = [.summarize, .reminders]
            requiresApproval = true
        } else {
            name = normalized.contains("新闻") ? "AI 产品早报" : "我的新 Agent"
            category = .research
            theme = .acid
            selectedTools = [.webSearch, .summarize, .notifications]
        }
        summary = request
        instructions = "根据以下目标完成任务：\(request)。先收集必要信息，再输出清晰、可核对的结果；遇到敏感操作时暂停并请求确认。"
    }

    @MainActor
    private func runTrial() async {
        guard trialState != .running, validationMessages.isEmpty else { return }
        trialState = .running
        trialResponse = nil
        trialStartedAt = .now
        do {
            let response = try await AgentAPIClient.shared.run(
                card: draftCard,
                input: draftCard.summary
            )
            trialDuration = trialStartedAt.map { Date().timeIntervalSince($0) }
            trialResponse = response
            trialState = .succeeded
        } catch {
            trialDuration = trialStartedAt.map { Date().timeIntervalSince($0) }
            trialState = .failed(error.localizedDescription)
        }
    }

    private func saveAfterSuccessfulTrial() {
        guard trialState == .succeeded, let response = trialResponse else { return }
        let steps = [
            AgentRunStep(
                title: "理解任务",
                detail: "已读取创建草稿的默认任务",
                status: .completed
            ),
            AgentRunStep(
                title: "创建前试运行",
                detail: "结果已生成并随卡片保存",
                status: .completed
            )
        ] + response.pendingActions.map { action in
            AgentRunStep(
                title: action,
                detail: "等待你确认",
                actionName: action,
                status: .pending
            )
        }
        let resultSummary = response.result
            .replacingOccurrences(of: "\n", with: " ")
            .prefix(60)
        let firstRun = AgentRun(
            input: draftCard.summary,
            summary: String(resultSummary),
            result: response.result,
            sources: response.sources,
            pendingActions: response.pendingActions,
            toolRequests: response.toolRequests,
            usedTools: response.usedTools,
            totalTokens: response.usage?.totalTokens,
            steps: steps,
            durationSeconds: trialDuration
        )
        var savedCard = draftCard
        savedCard.runs = [firstRun]
        clearPersistedDraft()
        onSave(savedCard)
        dismiss()
    }

    private func draftDidChange() {
        if trialState != .notStarted {
            trialState = .notStarted
            trialResponse = nil
            trialStartedAt = nil
            trialDuration = nil
        }
        persistDraft()
    }

    private func persistDraft() {
        guard !request.isEmpty || !name.isEmpty else { return }
        let draft = PersistedAgentDraft(
            step: step,
            selectedTemplateID: selectedTemplateID,
            request: request,
            name: name,
            summary: summary,
            instructions: instructions,
            category: category,
            theme: theme,
            tools: AgentTool.available.filter(selectedTools.contains),
            scheduleRule: scheduleRule,
            requiresApproval: requiresApproval,
            savedAt: .now
        )
        guard let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: Self.persistedDraftKey)
    }

    private func loadRecoverableDraft() {
        guard
            let data = UserDefaults.standard.data(forKey: Self.persistedDraftKey),
            let draft = try? JSONDecoder().decode(PersistedAgentDraft.self, from: data)
        else { return }
        recoverableDraft = draft
    }

    private func restore(_ draft: PersistedAgentDraft) {
        selectedTemplateID = draft.selectedTemplateID
        request = draft.request
        name = draft.name
        summary = draft.summary
        instructions = draft.instructions
        category = draft.category
        theme = draft.theme
        selectedTools = Set(draft.tools)
        scheduleRule = draft.scheduleRule
        requiresApproval = draft.requiresApproval
            || selectedTools.contains(.calendar)
            || selectedTools.contains(.reminders)
            || selectedTools.contains(.shortcuts)
        step = min(max(draft.step, 0), 3)
        recoverableDraft = nil
    }

    private func clearPersistedDraft() {
        UserDefaults.standard.removeObject(forKey: Self.persistedDraftKey)
        recoverableDraft = nil
    }
}
