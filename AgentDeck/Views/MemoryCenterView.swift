import SwiftUI

struct MemoryCenterView: View {
    @EnvironmentObject private var store: AgentStore
    @State private var isAdding = false
    @State private var memoryToDelete: AgentMemory?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("长期记忆").font(.title2.weight(.semibold))
                    Text("只有你添加并分配的内容才会提供给 Agent。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("添加", systemImage: "plus") { isAdding = true }
                    .buttonStyle(.borderedProminent)
            }

            Toggle(isOn: $store.memoryEnabled) {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("允许 Agent 使用长期记忆")
                        Text(store.memoryEnabled ? "已开启，仅按分配范围使用" : "默认关闭，不会发送给模型")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: store.memoryEnabled ? "brain.fill" : "brain")
                }
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            if store.memories.isEmpty {
                ContentUnavailableView(
                    "还没有长期记忆",
                    systemImage: "brain.head.profile",
                    description: Text("添加偏好或背景，并明确选择哪些 Agent 可以使用。")
                )
                .frame(minHeight: 260)
            } else {
                ForEach(store.memories) { memory in
                    memoryRow(memory)
                }
            }
        }
        .sheet(isPresented: $isAdding) {
            AddMemoryView()
                .environmentObject(store)
        }
        .confirmationDialog(
            "删除这条长期记忆？",
            isPresented: Binding(
                get: { memoryToDelete != nil },
                set: { if !$0 { memoryToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let memoryToDelete { store.deleteMemory(memoryToDelete.id) }
                memoryToDelete = nil
            }
            Button("取消", role: .cancel) { memoryToDelete = nil }
        } message: {
            Text("删除后，所有 Agent 都不会再收到这条内容。")
        }
    }

    private func memoryRow(_ memory: AgentMemory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: "quote.opening")
                    .foregroundStyle(.secondary)
                Text(memory.content)
                    .font(.body)
                    .textSelection(.enabled)
                Spacer()
                Button("删除", systemImage: "trash", role: .destructive) {
                    memoryToDelete = memory
                }
                .labelStyle(.iconOnly)
            }
            Divider()
            LabeledContent("来源", value: memory.source)
            LabeledContent("创建时间") {
                Text(memory.createdAt, format: .dateTime.year().month().day().hour().minute())
            }
            LabeledContent("使用它的 Agent", value: agentNames(for: memory))
        }
        .font(.caption)
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func agentNames(for memory: AgentMemory) -> String {
        let names = memory.agentIDs.compactMap { store.card(with: $0)?.name }
        return names.isEmpty ? "尚未分配" : names.joined(separator: "、")
    }
}

private struct AddMemoryView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AgentStore
    @State private var content = ""
    @State private var selectedAgentIDs: Set<UUID> = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("例如：我偏好简洁的中文回答", text: $content, axis: .vertical)
                        .lineLimit(4...10)
                } header: {
                    Text("记忆内容")
                } footer: {
                    Text("请勿保存密码、API Key、身份证号或其他敏感凭据。")
                }

                Section {
                    ForEach(store.cards) { card in
                        Toggle(isOn: selectionBinding(card.id)) {
                            Label(card.name, systemImage: card.category.systemImage)
                        }
                    }
                } header: {
                    Text("允许哪些 Agent 使用")
                } footer: {
                    Text("未选中的 Agent 不会收到这条记忆。")
                }
            }
            .navigationTitle("添加长期记忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.addMemory(content: content, agentIDs: Array(selectedAgentIDs))
                        dismiss()
                    }
                    .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedAgentIDs.isEmpty)
                }
            }
        }
    }

    private func selectionBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { selectedAgentIDs.contains(id) },
            set: { selected in
                if selected { selectedAgentIDs.insert(id) } else { selectedAgentIDs.remove(id) }
            }
        )
    }
}
