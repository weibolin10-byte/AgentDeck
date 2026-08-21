import SwiftUI

struct FileCenterView: View {
    @EnvironmentObject private var store: AgentStore
    @State private var selectedFile: AgentGeneratedFile?
    @State private var fileToRename: AgentGeneratedFile?
    @State private var fileToDelete: AgentGeneratedFile?
    @State private var proposedName = ""
    @State private var message: String?

    var body: some View {
        Group {
            if store.generatedFiles.isEmpty {
                ContentUnavailableView(
                    "还没有生成文件",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("Agent 使用“文件”工具后，生成内容会集中显示在这里。")
                )
            } else {
                List {
                    ForEach(store.generatedFiles) { item in
                        Button { selectedFile = item } label: {
                            fileRow(item)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button("删除", systemImage: "trash", role: .destructive) {
                                fileToDelete = item
                            }
                            Button("重命名", systemImage: "pencil") {
                                proposedName = item.artifact.name
                                fileToRename = item
                            }
                            .tint(.blue)
                        }
                    }
                }
            }
        }
        .navigationTitle("生成文件")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedFile) { item in
            GeneratedFilePreview(item: item)
        }
        .alert("重命名文件", isPresented: Binding(
            get: { fileToRename != nil },
            set: { if !$0 { fileToRename = nil } }
        )) {
            TextField("文件名", text: $proposedName)
            Button("保存") { renameSelectedFile() }
            Button("取消", role: .cancel) { fileToRename = nil }
        }
        .confirmationDialog("删除这个文件？", isPresented: Binding(
            get: { fileToDelete != nil },
            set: { if !$0 { fileToDelete = nil } }
        ), titleVisibility: .visible) {
            Button("删除文件", role: .destructive) { deleteSelectedFile() }
            Button("取消", role: .cancel) { fileToDelete = nil }
        } message: {
            Text("文件和运行记录中的文件入口都会被删除，此操作无法撤销。")
        }
        .alert("文件操作", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("好") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func fileRow(_ item: AgentGeneratedFile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.exists ? "doc.text.fill" : "doc.badge.ellipsis")
                .font(.title3)
                .frame(width: 38, height: 38)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.artifact.name).font(.headline).lineLimit(1)
                Text("\(item.cardName) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(item.createdAt, format: .dateTime.month().day().hour().minute())
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
    }

    private func renameSelectedFile() {
        guard let fileToRename else { return }
        do {
            try store.renameGeneratedFile(fileToRename, to: proposedName)
            message = "文件已重命名。"
        } catch { message = error.localizedDescription }
        self.fileToRename = nil
    }

    private func deleteSelectedFile() {
        guard let fileToDelete else { return }
        do {
            try store.deleteGeneratedFile(fileToDelete)
            message = "文件已删除。"
        } catch { message = error.localizedDescription }
        self.fileToDelete = nil
    }
}

private struct GeneratedFilePreview: View {
    @Environment(\.dismiss) private var dismiss
    let item: AgentGeneratedFile

    private var content: String {
        (try? String(contentsOf: item.artifact.fileURL, encoding: .utf8)) ?? "无法读取这个文件。"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding()
            }
            .navigationTitle(item.artifact.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if item.exists {
                        ShareLink(item: item.artifact.fileURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }
}
