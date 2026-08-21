import SwiftUI

struct ScheduleEditorSection: View {
    @Binding var rule: AgentScheduleRule?

    private var isEnabled: Binding<Bool> {
        Binding(
            get: { rule != nil },
            set: { enabled in
                rule = enabled ? (rule ?? .daily()) : nil
            }
        )
    }

    var body: some View {
        Section {
            Toggle("设置定时任务", isOn: isEnabled)

            if rule != nil {
                Picker("重复", selection: kindBinding) {
                    ForEach(AgentScheduleKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }

                if rule?.kind == .once {
                    DatePicker(
                        "运行时间",
                        selection: onceDateBinding,
                        in: Date.now...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                } else {
                    DatePicker(
                        "运行时间",
                        selection: timeBinding,
                        displayedComponents: .hourAndMinute
                    )
                }

                if rule?.kind == .weekly {
                    weekdayPicker
                }

                Picker("错过任务", selection: missedPolicyBinding) {
                    ForEach(AgentMissedRunPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
            }
        } header: {
            Text("自动运行")
        } footer: {
            if let rule {
                Text("规则：\(rule.displayText)。iOS 后台执行时间由系统决定；需要准点运行时应保持 Mac Agent 服务在线。")
            }
        }
    }

    private var weekdayPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("运行日期")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 7) {
                ForEach(1...7, id: \.self) { weekday in
                    Button {
                        toggle(weekday)
                    } label: {
                        Text(AgentScheduleRule.weekdayName(weekday))
                            .font(.caption.weight(.semibold))
                            .frame(width: 32, height: 32)
                            .background(
                                (rule?.weekdays.contains(weekday) == true)
                                    ? Color.accentColor
                                    : Color(.tertiarySystemFill)
                            )
                            .foregroundStyle(
                                rule?.weekdays.contains(weekday) == true ? .white : .primary
                            )
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("星期\(AgentScheduleRule.weekdayName(weekday))")
                    .accessibilityAddTraits(
                        rule?.weekdays.contains(weekday) == true ? .isSelected : []
                    )
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var kindBinding: Binding<AgentScheduleKind> {
        Binding(
            get: { rule?.kind ?? .daily },
            set: { kind in
                guard var updated = rule else { return }
                updated.kind = kind
                if kind == .once, updated.onceDate == nil || updated.onceDate! <= .now {
                    updated.onceDate = Calendar.autoupdatingCurrent.date(
                        byAdding: .hour,
                        value: 1,
                        to: .now
                    )
                }
                rule = updated
            }
        )
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                let current = rule ?? .daily()
                return Calendar.autoupdatingCurrent.date(
                    bySettingHour: current.hour,
                    minute: current.minute,
                    second: 0,
                    of: .now
                ) ?? .now
            },
            set: { date in
                guard var updated = rule else { return }
                let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
                updated.hour = components.hour ?? updated.hour
                updated.minute = components.minute ?? updated.minute
                rule = updated
            }
        )
    }

    private var onceDateBinding: Binding<Date> {
        Binding(
            get: { rule?.onceDate ?? Date.now.addingTimeInterval(60 * 60) },
            set: { date in
                guard var updated = rule else { return }
                updated.onceDate = date
                let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
                updated.hour = components.hour ?? updated.hour
                updated.minute = components.minute ?? updated.minute
                rule = updated
            }
        )
    }

    private var missedPolicyBinding: Binding<AgentMissedRunPolicy> {
        Binding(
            get: { rule?.missedRunPolicy ?? .runWhenAvailable },
            set: { policy in
                guard var updated = rule else { return }
                updated.missedRunPolicy = policy
                rule = updated
            }
        )
    }

    private func toggle(_ weekday: Int) {
        guard var updated = rule else { return }
        if updated.weekdays.contains(weekday) {
            guard updated.weekdays.count > 1 else { return }
            updated.weekdays.remove(weekday)
        } else {
            updated.weekdays.insert(weekday)
        }
        rule = updated
    }
}
