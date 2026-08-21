import SwiftUI

struct AgentCardView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let card: AgentCard
    var isFavorite = false

    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                Text(card.name)
                    .font(.title.weight(.regular))
                    .fontWidth(.expanded)
                    .lineLimit(isAccessibilitySize ? nil : 2)
                    .foregroundStyle(card.theme.foregroundColor)
                Spacer(minLength: 4)
                if isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundStyle(card.theme.foregroundColor.opacity(0.8))
                        .accessibilityHidden(true)
                }
                if !card.isEnabled {
                    Image(systemName: "pause.fill")
                        .foregroundStyle(card.theme.foregroundColor.opacity(0.65))
                        .accessibilityHidden(true)
                }
            }

            Text(card.summary)
                .font(.subheadline)
                .foregroundStyle(card.theme.foregroundColor.opacity(0.76))
                .lineLimit(isAccessibilitySize ? nil : 3)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { pills; Spacer(minLength: 8); disclosure }
                VStack(alignment: .leading, spacing: 12) { pills; disclosure }
            }
        }
        .padding(isAccessibilitySize ? 22 : 26)
        .frame(maxWidth: .infinity, minHeight: isAccessibilitySize ? nil : 226, alignment: .topLeading)
        .background(card.theme.color)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(card.theme.foregroundColor.opacity(0.14), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.07), radius: 14, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("打开 Agent 详情和运行历史")
    }

    private var pills: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                cardPill(card.category.rawValue)
                cardPill(card.scheduleDisplayText ?? "\(card.tools.count) tools")
            }
            VStack(alignment: .leading, spacing: 8) {
                cardPill(card.category.rawValue)
                cardPill(card.scheduleDisplayText ?? "\(card.tools.count) tools")
            }
        }
    }

    private var disclosure: some View {
        Image(systemName: "chevron.right")
            .font(.headline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 52, height: 52)
            .background(Color(red: 0.08, green: 0.08, blue: 0.09))
            .clipShape(Circle())
            .accessibilityHidden(true)
    }

    private func cardPill(_ title: String) -> some View {
        Text(title)
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(card.theme.foregroundColor)
            .overlay { Capsule().stroke(card.theme.foregroundColor.opacity(0.42), lineWidth: 1.5) }
    }

    private var accessibilityText: String {
        let status = card.isEnabled ? "已启用" : "已暂停"
        let favorite = isFavorite ? "，已收藏" : ""
        let schedule = card.scheduleDisplayText.map { "，计划 \($0)" } ?? ""
        return "\(card.name)。\(card.summary)。\(status)\(favorite)，\(card.tools.count) 个工具\(schedule)"
    }
}
