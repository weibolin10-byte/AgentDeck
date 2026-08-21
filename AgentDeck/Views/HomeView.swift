import SwiftUI

private enum DeckSection: String, CaseIterable, Identifiable {
    case skills = "Skills"
    case schedules = "定时任务"
    case memory = "记忆"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .skills: "puzzlepiece.extension.fill"
        case .schedules: "alarm.fill"
        case .memory: "brain.fill"
        }
    }
}

private enum AgentSortOrder: String, CaseIterable, Identifiable {
    case manual = "默认顺序"
    case recent = "最近运行"
    case name = "名称"
    case category = "类型"

    var id: String { rawValue }
}

private enum AgentFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case favorites = "收藏"
    case enabled = "运行中"
    case paused = "已暂停"
    case failed = "有失败"

    var id: String { rawValue }
}

private enum AgentServiceState {
    case checking
    case online(String?)
    case offline
}

struct HomeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: AgentStore
    @EnvironmentObject private var accountStore: CloudAccountStore
    @State private var selectedSection = DeckSection.skills
    @State private var isCreatingAgent = false
    @State private var sortOrder = AgentSortOrder.manual
    @State private var serviceState = AgentServiceState.checking
    @State private var isShowingAccount = false
    @State private var syncTask: Task<Void, Never>?
    @State private var isShowingServiceSettings = false
    @State private var isShowingPendingActions = false
    @State private var searchText = ""
    @State private var selectedFilter = AgentFilter.all
    @State private var isShowingOnboarding = false
    @AppStorage("onboarding.completed.v1") private var hasCompletedOnboarding = false

    private var visibleCards: [AgentCard] {
        var filtered = switch selectedSection {
        case .skills:
            store.cards
        case .schedules:
            store.cards.filter { $0.effectiveScheduleRule != nil }
        case .memory:
            store.cards.filter { $0.category == .memory }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            filtered = filtered.filter { card in
                ([card.name, card.summary, card.instructions, card.category.rawValue]
                    + card.tools.map(\.name))
                    .contains { $0.localizedCaseInsensitiveContains(query) }
            }
        }

        filtered = filtered.filter { card in
            switch selectedFilter {
            case .all: true
            case .favorites: store.isFavorite(card.id)
            case .enabled: card.isEnabled
            case .paused: !card.isEnabled
            case .failed: card.runs.first?.succeeded == false
            }
        }

        switch sortOrder {
        case .manual:
            return filtered
        case .recent:
            return filtered.sorted {
                ($0.runs.first?.date ?? .distantPast) > ($1.runs.first?.date ?? .distantPast)
            }
        case .name:
            return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .category:
            return filtered.sorted { $0.category.rawValue < $1.category.rawValue }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    sectionPicker
                    serviceBanner

                    if selectedSection == .skills {
                        searchAndFilters
                        quickActions
                    }

                    if selectedSection == .memory {
                        MemoryCenterView()
                            .environmentObject(store)
                    } else if selectedSection == .schedules {
                        ScheduleManagementView(cards: visibleCards)
                            .environmentObject(store)
                    } else if visibleCards.isEmpty {
                        VStack(spacing: 16) {
                            ContentUnavailableView(
                                searchText.isEmpty && selectedFilter == .all ? "这里还没有 Agent" : "没有匹配的 Agent",
                                systemImage: "rectangle.stack.badge.plus",
                                description: Text(searchText.isEmpty && selectedFilter == .all
                                    ? "创建一张卡片，让它替你完成工作。"
                                    : "清除搜索或筛选条件后再试。")
                            )
                            Button(searchText.isEmpty && selectedFilter == .all ? "创建 Agent" : "清除条件") {
                                if searchText.isEmpty && selectedFilter == .all {
                                    isCreatingAgent = true
                                } else {
                                    searchText = ""
                                    selectedFilter = .all
                                }
                                AppHaptics.selection()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }
                        .frame(minHeight: 360)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 18)], spacing: 18) {
                            ForEach(visibleCards) { card in
                                NavigationLink(value: card.id) {
                                    AgentCardView(card: card, isFavorite: store.isFavorite(card.id))
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(store.isFavorite(card.id) ? "取消收藏" : "收藏", systemImage: store.isFavorite(card.id) ? "star.slash" : "star") {
                                        store.toggleFavorite(card.id)
                                        AppHaptics.selection()
                                    }
                                    Button("复制卡片", systemImage: "doc.on.doc") {
                                        store.duplicate(card.id)
                                        AppHaptics.success()
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 32)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in
                AgentDetailView(agentID: id)
            }
            .sheet(isPresented: $isCreatingAgent) {
                CreateAgentView { card in
                    store.add(card)
                }
            }
            .sheet(isPresented: $isShowingAccount) {
                AccountView()
                    .environmentObject(store)
                    .environmentObject(accountStore)
            }
            .sheet(isPresented: $isShowingPendingActions) {
                PendingActionsView()
                    .environmentObject(store)
            }
            .sheet(isPresented: $isShowingServiceSettings) {
                LocalServiceSettingsView {
                    Task {
                        await checkService()
                        await accountStore.sync(store: store)
                    }
                }
            }
            .fullScreenCover(isPresented: $isShowingOnboarding, onDismiss: {
                hasCompletedOnboarding = true
            }) {
                OnboardingView()
            }
            .task {
                if !hasCompletedOnboarding { isShowingOnboarding = true }
                await checkService()
                await accountStore.sync(store: store)
            }
            .refreshable {
                await checkService()
                await accountStore.sync(store: store)
            }
            .onChange(of: store.cards) {
                syncTask?.cancel()
                syncTask = Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    guard !Task.isCancelled else { return }
                    await accountStore.sync(store: store)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("AGENT DECK")
                    .font(.caption.weight(.semibold))
                    .tracking(1.6)
                    .foregroundStyle(.secondary)

                Text("我的卡包")
                    .font(.largeTitle.weight(.semibold))
            }

            Spacer()

            Button {
                isShowingPendingActions = true
                AppHaptics.selection()
            } label: {
                Image(systemName: "hand.raised.fill")
                    .font(.body.weight(.semibold))
                    .overlay(alignment: .topTrailing) {
                        if !store.pendingActions.isEmpty {
                            Text("\(min(store.pendingActions.count, 99))")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(.red)
                                .clipShape(Circle())
                                .offset(x: 9, y: -9)
                        }
                    }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel("待确认操作，共 \(store.pendingActions.count) 项")

            Button {
                isShowingAccount = true
            } label: {
                Image(systemName: accountStore.state == .synced
                    ? "person.crop.circle.fill.badge.checkmark"
                    : "person.crop.circle")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("账户与同步")

            Menu {
                Picker("卡片排序", selection: $sortOrder) {
                    ForEach(AgentSortOrder.allCases) { order in
                        Text(order.rawValue)
                            .tag(order)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.body.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel("卡片排序")

            Button {
                isCreatingAgent = true
                AppHaptics.selection()
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .accessibilityLabel("创建 Agent")
        }
    }

    private var sectionPicker: some View {
        Picker("卡包分类", selection: $selectedSection) {
            ForEach(DeckSection.allCases) { section in
                Label(section.rawValue, systemImage: section.systemImage)
                    .tag(section)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: selectedSection) { AppHaptics.selection() }
    }

    private var searchAndFilters: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索名称、说明或工具", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AgentFilter.allCases) { filter in
                        Button(filter.rawValue) {
                            selectedFilter = filter
                            AppHaptics.selection()
                        }
                        .buttonStyle(.bordered)
                        .tint(selectedFilter == filter ? .primary : .secondary)
                        .background(selectedFilter == filter ? Color.primary.opacity(0.1) : .clear)
                        .clipShape(Capsule())
                        .frame(minHeight: 44)
                        .accessibilityAddTraits(selectedFilter == filter ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var quickActions: some View {
        let failureCount = store.cards.filter { $0.runs.first?.succeeded == false }.count
        return HStack(spacing: 10) {
            Button {
                isShowingPendingActions = true
                AppHaptics.selection()
            } label: {
                Label("待确认 \(store.pendingActions.count)", systemImage: "hand.raised.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("待确认操作，共 \(store.pendingActions.count) 项")

            Button {
                selectedFilter = .failed
                AppHaptics.selection()
            } label: {
                Label("失败 \(failureCount)", systemImage: "exclamationmark.triangle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(failureCount == 0)
            .accessibilityLabel("最近运行失败的 Agent，共 \(failureCount) 个")
        }
    }

    private var serviceBanner: some View {
        HStack(spacing: 10) {
            switch serviceState {
            case .checking:
                ProgressView()
                    .controlSize(.small)
                Text("正在检查 Agent 服务…")
            case .online(let model):
                Circle()
                    .fill(.green)
                    .frame(width: 8, height: 8)
                Text(model.map { "Agent 服务已连接 · \($0)" } ?? "Agent 服务已连接")
            case .offline:
                Circle()
                    .fill(.orange)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地 Agent 服务不可用")
                    Text("卡片仍可离线编辑")
                        .font(.caption2)
                }
                Spacer()
                Button("设置") {
                    isShowingServiceSettings = true
                }
                .font(.caption.weight(.semibold))
            }

            if case .offline = serviceState {
                EmptyView()
            } else {
                Spacer()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @MainActor
    private func checkService() async {
        serviceState = .checking
        do {
            let health = try await AgentAPIClient.shared.health()
            serviceState = health.ok ? .online(health.model) : .offline
        } catch {
            serviceState = .offline
        }
    }

}

#Preview {
    HomeView()
        .environmentObject(AgentStore(filename: "preview-agents.json"))
        .environmentObject(CloudAccountStore())
}
