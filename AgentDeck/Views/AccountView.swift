import SwiftUI
import AuthenticationServices
import CryptoKit
import Security

struct AccountView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AgentStore
    @EnvironmentObject private var accountStore: CloudAccountStore
    @State private var currentNonce: String?
    @State private var isShowingGuide = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(.primary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(accountStore.account?.displayName ?? "本机账户")
                                .font(.headline)
                            Text(accountSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                #if LOCAL_DEVICE
                Section("本地安装版本") {
                    Label("已关闭 Apple 登录和远程推送签名", systemImage: "iphone.gen3")
                    Text("这个构建专门用于通过 Personal Team 安装到自己的 iPhone，不影响 Agent 卡片、模型运行和本地同步。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                #else
                if accountStore.account?.isAppleLinked != true {
                    Section("账户升级") {
                        SignInWithAppleButton(.continue) { request in
                            let nonce = randomNonceString()
                            currentNonce = nonce
                            request.requestedScopes = [.fullName, .email]
                            request.nonce = sha256(nonce)
                        } onCompletion: { result in
                            handleAppleAuthorization(result)
                        }
                        .signInWithAppleButtonStyle(.black)
                        .frame(height: 48)

                        Text("连接后，服务端会验证 Apple 签名，再把本机账户升级为可跨设备识别的账户。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("完成通知") {
                    LabeledContent("状态", value: accountStore.notificationStatus)
                    Button("开启任务完成通知", systemImage: "bell.badge") {
                        Task { await accountStore.requestNotifications() }
                    }
                }
                #endif

                Section("云端同步") {
                    LabeledContent("状态") {
                        HStack(spacing: 7) {
                            if accountStore.state == .connecting || accountStore.state == .syncing {
                                ProgressView().controlSize(.small)
                            } else {
                                Circle()
                                    .fill(statusColor)
                                    .frame(width: 8, height: 8)
                            }
                            Text(accountStore.statusTitle)
                        }
                    }

                    if let date = accountStore.lastSyncedAt {
                        LabeledContent("最近同步") {
                            Text(date, style: .relative)
                        }
                    }

                    if let detail = accountStore.statusDetail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button("立即同步", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await accountStore.sync(store: store) }
                    }
                    .disabled(accountStore.state == .connecting || accountStore.state == .syncing)
                }

                Section("本地服务") {
                    NavigationLink {
                        LocalServiceSettingsView {
                            Task { await accountStore.sync(store: store) }
                        }
                    } label: {
                        Label("Mac 服务地址与连接测试", systemImage: "desktopcomputer")
                    }
                }

                Section("数据") {
                    NavigationLink {
                        DataManagementView()
                            .environmentObject(store)
                            .environmentObject(accountStore)
                    } label: {
                        Label("数据、备份与恢复", systemImage: "externaldrive")
                    }
                }

                Section("工具") {
                    NavigationLink {
                        ToolPermissionsView()
                    } label: {
                        Label("工具权限中心", systemImage: "checkmark.shield")
                    }
                    NavigationLink {
                        FileCenterView()
                            .environmentObject(store)
                    } label: {
                        Label("生成文件中心", systemImage: "folder")
                    }
                    Button("再次查看使用引导", systemImage: "questionmark.circle") {
                        isShowingGuide = true
                    }
                }

                Section("后台任务") {
                    Label("云端调度器负责准点运行，iPhone 负责同步结果", systemImage: "server.rack")
                    Text("当前本机服务已经具备持续调度能力；部署到持续在线的 HTTPS 服务后，即使 App 没有打开也可以执行任务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let message = accountStore.accountMessage {
                    Section {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("账户与同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $isShowingGuide) {
                OnboardingView()
            }
        }
    }

    private func handleAppleAuthorization(
        _ result: Result<ASAuthorization, Error>
    ) {
        guard
            case .success(let authorization) = result,
            let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
            let tokenData = credential.identityToken,
            let identityToken = String(data: tokenData, encoding: .utf8),
            let nonce = currentNonce
        else {
            return
        }

        let displayName = PersonNameComponentsFormatter.localizedString(
            from: credential.fullName ?? PersonNameComponents(),
            style: .default
        )
        Task {
            await accountStore.linkApple(
                identityToken: identityToken,
                nonce: nonce,
                displayName: displayName.isEmpty ? nil : displayName
            )
        }
    }

    private func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func randomNonceString(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var random = [UInt8](repeating: 0, count: length)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else {
            return UUID().uuidString
        }
        for byte in random {
            result.append(charset[Int(byte) % charset.count])
        }
        return result
    }

    private var statusColor: Color {
        switch accountStore.state {
        case .synced: .green
        case .conflictResolved: .blue
        case .offline: .orange
        default: .secondary
        }
    }

    private var accountSubtitle: String {
        if accountStore.account?.isAppleLinked == true {
            return "Apple ID 已连接，可扩展到多设备同步"
        }
        #if LOCAL_DEVICE
        return "本地安装版本"
        #else
        return "当前为本机账户，可升级为 Apple ID"
        #endif
    }
}
