import SwiftUI
import UniformTypeIdentifiers

struct DataManagementView: View {
    @EnvironmentObject private var store: AgentStore
    @EnvironmentObject private var accountStore: CloudAccountStore
    @State private var exportURL: URL?
    @State private var isImporting = false
    @State private var importPreview: BackupPreview?
    @State private var message: String?
    @State private var showDeleteFirst = false
    @State private var showDeleteFinal = false
    @State private var deleteConfirmation = ""

    var body: some View {
        List {
            Section {
                LabeledContent("卡片与运行记录", value: "\(store.cards.count) 张")
                LabeledContent("长期记忆", value: "\(store.memories.count) 条")
                LabeledContent("生成文件", value: "\(store.generatedFiles.filter(\.exists).count) 个")
            } header: {
                Text("本地数据")
            } footer: {
                Text("API Key、同步令牌和第三方连接器凭据不进入备份。")
            }

            Section("备份") {
                Button("创建 JSON 备份", systemImage: "square.and.arrow.up") {
                    createBackup()
                }
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("分享最新备份", systemImage: "paperplane")
                    }
                }
                Button("从备份导入", systemImage: "square.and.arrow.down") {
                    isImporting = true
                }
            }

            Section {
                Button("删除全部本地数据", systemImage: "trash", role: .destructive) {
                    showDeleteFirst = true
                }
            } header: {
                Text("危险操作")
            } footer: {
                Text("将删除本机卡片、运行记录、长期记忆、生成文件、账户状态和连接器凭据。Mac 服务端已有的同步副本不会自动删除。")
            }
        }
        .navigationTitle("数据与备份")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImportSelection(result)
        }
        .sheet(item: $importPreview) { preview in
            BackupImportPreviewView(preview: preview) { policy in
                restore(preview, policy: policy)
            }
        }
        .confirmationDialog(
            "删除全部本地数据？",
            isPresented: $showDeleteFirst,
            titleVisibility: .visible
        ) {
            Button("继续", role: .destructive) {
                deleteConfirmation = ""
                showDeleteFinal = true
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作不可撤销。建议先创建并分享一份备份。")
        }
        .alert("最后确认", isPresented: $showDeleteFinal) {
            TextField("输入“删除”", text: $deleteConfirmation)
            Button("永久删除", role: .destructive) {
                Task { await deleteAllData() }
            }
            .disabled(deleteConfirmation != "删除")
            Button("取消", role: .cancel) {}
        } message: {
            Text("请输入“删除”以确认清除全部本地内容和本机凭据。")
        }
        .alert("数据与备份", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("好") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func createBackup() {
        do {
            exportURL = try BackupService.export(store: store)
            message = "备份已生成，请点击“分享最新备份”保存到文件或其他位置。"
        } catch { message = error.localizedDescription }
    }

    private func handleImportSelection(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            importPreview = try BackupService.preview(data: data, store: store)
        } catch { message = error.localizedDescription }
    }

    private func restore(_ preview: BackupPreview, policy: BackupImportPolicy) {
        do {
            try BackupService.restore(preview, policy: policy, store: store)
            importPreview = nil
            message = policy == .replaceAll
                ? "备份已完整恢复。"
                : "备份已合并；冲突项目保留了当前版本。"
        } catch {
            message = "导入失败，当前数据已保留：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func deleteAllData() async {
        do {
            try store.deleteAllLocalData()
            try await ConnectorCredentialStore.shared.revokeAll()
            await AgentToolExecutor.shared.clearExecutionHistory()
            accountStore.clearLocalState()
            UserDefaults.standard.removeObject(forKey: "agent.creation.draft.v1")
            exportURL = nil
            message = "全部本地数据已删除。此操作无法通过 App 恢复。"
        } catch {
            message = "删除未完成：\(error.localizedDescription)"
        }
    }
}

private struct BackupImportPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let preview: BackupPreview
    let onImport: (BackupImportPolicy) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("备份内容") {
                    LabeledContent("版本", value: "Schema \(preview.backup.schemaVersion)")
                    LabeledContent("导出时间") {
                        Text(preview.backup.exportedAt, format: .dateTime.year().month().day().hour().minute())
                    }
                    LabeledContent("卡片", value: "\(preview.backup.cards.count)")
                    LabeledContent("长期记忆", value: "\(preview.backup.memories.count)")
                    LabeledContent("文件", value: "\(preview.backup.files.count)")
                }

                Section("冲突预览") {
                    LabeledContent("同 ID 卡片", value: "\(preview.cardConflicts)")
                    LabeledContent("同 ID 记忆", value: "\(preview.memoryConflicts)")
                    LabeledContent("同路径不同文件", value: "\(preview.fileConflicts)")
                }

                Section {
                    Button("合并并保留当前冲突项", systemImage: "arrow.triangle.merge") {
                        onImport(.mergeKeepCurrent)
                    }
                    Button("用备份替换全部数据", systemImage: "arrow.clockwise", role: .destructive) {
                        onImport(.replaceAll)
                    }
                } footer: {
                    Text("导入会先验证全部数据和文件校验值；任一步失败都会回滚，不直接覆盖当前卡包。")
                }
            }
            .navigationTitle("导入预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
