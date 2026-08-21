import SwiftUI

struct LocalServiceSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    let onSaved: () -> Void

    @StateObject private var discovery = LocalServiceDiscovery()

    @State private var address = ""
    @State private var isTesting = false
    @State private var testMessage: String?
    @State private var testSucceeded = false
    @State private var diagnostics: AgentServiceDiagnostics?

    private var bundledAddress: String {
        Bundle.main.object(forInfoDictionaryKey: "AGENT_API_BASE_URL") as? String
            ?? "http://127.0.0.1:8787"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("例如：BerlindeMacBook-Air.local", text: $address)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()

                    Button("测试连接", systemImage: "network") {
                        Task { await testConnection() }
                    }
                    .disabled(isTesting || normalizedURL == nil)

                    if isTesting {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在连接 Mac…")
                        }
                        .foregroundStyle(.secondary)
                    } else if let testMessage {
                        Label(
                            testMessage,
                            systemImage: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(testSucceeded ? .green : .orange)
                    }
                } header: {
                    Text("Mac 服务地址")
                } footer: {
                    Text("iPhone 和 Mac 必须连接同一个 Wi‑Fi；Mac 上的 AgentDeck 服务需要保持运行。可以只输入主机名或 IP，端口默认使用 8787。")
                }

                Section("当前设备") {
                    LabeledContent("本地版默认地址", value: bundledAddress)
                    Button("恢复默认地址", systemImage: "arrow.counterclockwise") {
                        address = bundledAddress
                        testMessage = nil
                    }
                }

                if discovery.isSearching || !discovery.services.isEmpty {
                    Section("自动发现的 Mac") {
                        if discovery.isSearching && discovery.services.isEmpty {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("正在通过 Bonjour 查找 AgentDeck…")
                            }
                            .foregroundStyle(.secondary)
                        }
                        ForEach(discovery.services) { service in
                            Button {
                                address = service.url.absoluteString
                                Task { await testConnection() }
                            } label: {
                                HStack {
                                    Label(service.name, systemImage: "desktopcomputer")
                                    Spacer()
                                    Text(service.host)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if let diagnostics {
                    Section("服务诊断") {
                        LabeledContent("模型", value: [diagnostics.provider, diagnostics.model].compactMap { $0 }.joined(separator: " / "))
                        LabeledContent("运行时间", value: uptimeText(diagnostics.uptimeSeconds))
                        LabeledContent("准点调度", value: diagnostics.schedulerEnabled == true ? "已启用" : "未启用")
                        LabeledContent("时区", value: diagnostics.timeZone ?? "未知")
                        LabeledContent("数据存储", value: diagnostics.storage ?? "未知")
                        LabeledContent("日志轮转", value: diagnostics.logRotation ?? "未知")
                    }
                }

                Section("无法连接时") {
                    Label("确认 Mac 后端终端显示正在监听 8787 端口", systemImage: "terminal")
                    Label("确认 iPhone 已允许 AgentDeck 访问本地网络", systemImage: "wifi")
                    Label("如果 Mac 的 IP 改变，可在这里重新填写", systemImage: "iphone.and.arrow.forward")
                }
            }
            .navigationTitle("本地服务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(normalizedURL == nil)
                }
            }
            .onAppear {
                address = UserDefaults.standard.string(
                    forKey: AgentServiceConfiguration.overrideKey
                ) ?? bundledAddress
                discovery.start()
            }
            .onDisappear {
                discovery.stop()
            }
        }
    }

    private var normalizedURL: URL? {
        AgentServiceConfiguration.normalizedURL(from: address)
    }

    private func testConnection() async {
        guard let url = normalizedURL else { return }
        isTesting = true
        defer { isTesting = false }
        do {
            let health = try await AgentAPIClient.shared.health(at: url)
            testSucceeded = health.ok
            diagnostics = try? await AgentAPIClient.shared.diagnostics(at: url)
            let model = [health.provider, health.model].compactMap { $0 }.joined(separator: " / ")
            testMessage = health.ok
                ? (model.isEmpty ? "已连接到 AgentDeck 服务" : "已连接 · \(model)")
                : "服务返回异常"
        } catch {
            testSucceeded = false
            diagnostics = nil
            testMessage = "无法连接，请检查地址和 Wi‑Fi"
        }
    }

    private func save() {
        guard let url = normalizedURL else { return }
        UserDefaults.standard.set(
            url.absoluteString,
            forKey: AgentServiceConfiguration.overrideKey
        )
        onSaved()
        dismiss()
    }

    private func uptimeText(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3_600 { return "\(seconds / 60) 分钟" }
        return "\(seconds / 3_600) 小时 \((seconds % 3_600) / 60) 分钟"
    }
}
