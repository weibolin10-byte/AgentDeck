import SwiftUI
import UIKit

enum AppHaptics {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0

    private let pages: [(String, String, String, Color)] = [
        ("创建 Agent", "把目标、工具和运行方式装进一张卡片，随时修改。", "rectangle.stack.badge.plus", .purple),
        ("运行与记录", "打开卡片即可试运行，并在同一处查看结果与历史。", "play.circle.fill", .blue),
        ("待你确认", "日历、提醒等写入操作会先停下来，等你检查后执行。", "hand.raised.fill", .orange),
        ("连接本地服务", "Mac 上的服务负责调用模型和定时任务；离线时卡片仍可编辑。", "desktopcomputer", .green)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { index in
                        let item = pages[index]
                        VStack(spacing: 26) {
                            Image(systemName: item.2)
                                .font(.system(size: 58, weight: .medium))
                                .foregroundStyle(item.3)
                                .frame(width: 128, height: 128)
                                .background(item.3.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                                .accessibilityHidden(true)
                            Text(item.0).font(.largeTitle.bold()).multilineTextAlignment(.center)
                            Text(item.1)
                                .font(.title3)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                        .padding(28)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                Button(page == pages.count - 1 ? "开始使用" : "下一步") {
                    AppHaptics.selection()
                    if page == pages.count - 1 {
                        dismiss()
                    } else if reduceMotion {
                        page += 1
                    } else {
                        withAnimation { page += 1 }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity, minHeight: 48)
                .padding(.horizontal, 24)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("跳过") { dismiss() } }
            }
        }
    }
}
