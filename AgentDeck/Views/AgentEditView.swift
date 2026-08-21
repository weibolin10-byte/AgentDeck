import SwiftUI

struct AgentEditView: View {
    @Environment(\.dismiss) private var dismiss

    let card: AgentCard
    let onSave: (AgentCard) -> Void

    @State private var name: String
    @State private var summary: String
    @State private var instructions: String
    @State private var category: AgentCategory
    @State private var theme: AgentTheme
    @State private var selectedTools: Set<AgentTool>
    @State private var scheduleRule: AgentScheduleRule?
    @State private var requiresApproval: Bool

    init(card: AgentCard, onSave: @escaping (AgentCard) -> Void) {
        self.card = card
        self.onSave = onSave
        _name = State(initialValue: card.name)
        _summary = State(initialValue: card.summary)
        _instructions = State(initialValue: card.instructions)
        _category = State(initialValue: card.category)
        _theme = State(initialValue: card.theme)
        _selectedTools = State(initialValue: Set(card.tools))
        _scheduleRule = State(initialValue: card.effectiveScheduleRule)
        _requiresApproval = State(initialValue: card.requiresApproval)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("卡片") {
                    TextField("名称", text: $name)
                    TextField("一句话介绍", text: $summary, axis: .vertical)
                        .lineLimit(2...4)
                    Picker("类型", selection: $category) {
                        ForEach(AgentCategory.allCases) { item in
                            Label(item.rawValue, systemImage: item.systemImage)
                                .tag(item)
                        }
                    }
                }

                Section("工作指令") {
                    TextField("Agent 指令", text: $instructions, axis: .vertical)
                        .lineLimit(5...10)
                }

                Section("卡片颜色") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6)) {
                        ForEach(AgentTheme.allCases) { item in
                            Button {
                                theme = item
                            } label: {
                                Circle()
                                    .fill(item.color)
                                    .frame(width: 34, height: 34)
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

                Section("工具") {
                    ForEach(AgentTool.available) { tool in
                        Toggle(isOn: toolBinding(tool)) {
                            Label(tool.name, systemImage: tool.systemImage)
                        }
                    }
                }

                ScheduleEditorSection(rule: $scheduleRule)

                Section("安全") {
                    Toggle("执行敏感动作前询问我", isOn: $requiresApproval)
                        .disabled(hasSensitiveTools)
                }
            }
            .navigationTitle("编辑 Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") {
                        dismiss()
                    }
                    .labelStyle(.iconOnly)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", systemImage: "checkmark") {
                        save()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isValid)
                }
            }
        }
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasSensitiveTools: Bool {
        selectedTools.contains(.calendar)
            || selectedTools.contains(.reminders)
            || selectedTools.contains(.shortcuts)
    }

    private func toolBinding(_ tool: AgentTool) -> Binding<Bool> {
        Binding(
            get: { selectedTools.contains(tool) },
            set: { selected in
                if selected {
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

    private func save() {
        var updated = card
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.category = category
        updated.theme = theme
        updated.tools = AgentTool.available.filter(selectedTools.contains)
        updated.schedule = scheduleRule?.legacyString
        updated.scheduleRule = scheduleRule
        updated.requiresApproval = requiresApproval || hasSensitiveTools
        onSave(updated)
        dismiss()
    }
}
