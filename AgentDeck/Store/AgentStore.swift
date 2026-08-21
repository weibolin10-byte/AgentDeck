import Foundation

struct AgentPendingAction: Identifiable, Hashable {
    var id: UUID { request.id }
    let cardID: UUID
    let runID: UUID
    let cardName: String
    let request: ToolRequest
    let input: String
    let result: String
    let runDate: Date

    var tool: AgentTool? {
        AgentTool.available.first { $0.name == request.action }
    }

    var action: String { request.action }
}

struct AgentRunSession {
    enum State { case running, completed, failed }

    var state: State = .running
    var progress = "正在发送任务…"
    var result: String?
    var sources: [AgentResultSource] = []
    var pendingActions: [String] = []
    var usage: AgentUsage?
    var artifacts: [AgentArtifact] = []
    var timeline: [AgentRunStep] = []
    var toolMessage: String?
    var errorMessage: String?

    var isRunning: Bool { state == .running }
}

@MainActor
final class AgentStore: ObservableObject {
    @Published private(set) var cards: [AgentCard] = []
    @Published private(set) var memories: [AgentMemory] = []
    @Published private(set) var favoriteIDs: Set<UUID> = []
    @Published private(set) var runSessions: [UUID: AgentRunSession] = [:]
    @Published var memoryEnabled: Bool {
        didSet { defaults.set(memoryEnabled, forKey: memoryEnabledKey) }
    }

    private let saveURL: URL
    private let memoryURL: URL
    private let defaults: UserDefaults
    private let memoryEnabledKey: String
    private let favoriteIDsKey: String

    var pendingActions: [AgentPendingAction] {
        cards.flatMap { card in
            card.runs.flatMap { run in
                run.effectiveToolRequests.compactMap { request in
                    guard let result = run.result else { return nil }
                    return AgentPendingAction(
                        cardID: card.id,
                        runID: run.id,
                        cardName: card.name,
                        request: request,
                        input: run.input ?? card.summary,
                        result: result,
                        runDate: run.date
                    )
                }
            }
        }
        .sorted { $0.runDate > $1.runDate }
    }

    init(filename: String = "agents.json", defaults: UserDefaults = .standard) {
        let directory = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        saveURL = directory.appendingPathComponent(filename)
        let baseName = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        memoryURL = directory.appendingPathComponent("\(baseName)-memories.json")
        self.defaults = defaults
        memoryEnabledKey = "memory.enabled.\(baseName)"
        favoriteIDsKey = "favorites.\(baseName)"
        memoryEnabled = defaults.bool(forKey: memoryEnabledKey)
        favoriteIDs = Set(
            defaults.stringArray(forKey: favoriteIDsKey)?.compactMap(UUID.init(uuidString:)) ?? []
        )
        load()
        loadMemories()
    }

    var generatedFiles: [AgentGeneratedFile] {
        cards.flatMap { card in
            card.runs.flatMap { run in
                (run.artifacts ?? []).map { artifact in
                    AgentGeneratedFile(
                        artifact: artifact,
                        cardID: card.id,
                        runID: run.id,
                        cardName: card.name,
                        createdAt: run.date
                    )
                }
            }
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    func memories(for cardID: UUID) -> [AgentMemory] {
        guard memoryEnabled else { return [] }
        return memories.filter { $0.agentIDs.contains(cardID) }
    }

    func addMemory(content: String, agentIDs: [UUID]) {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        memories.insert(AgentMemory(content: String(clean.prefix(1_000)), agentIDs: agentIDs), at: 0)
        saveMemories()
    }

    func deleteMemory(_ id: UUID) {
        memories.removeAll { $0.id == id }
        saveMemories()
    }

    func add(_ card: AgentCard) {
        cards.insert(card, at: 0)
        save()
    }

    func update(_ card: AgentCard) {
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
        cards[index] = card
        save()
    }

    @discardableResult
    func duplicate(_ id: UUID) -> UUID? {
        guard let original = card(with: id) else { return nil }
        let copy = AgentCard(
            name: "\(original.name) 副本",
            summary: original.summary,
            instructions: original.instructions,
            category: original.category,
            theme: original.theme,
            tools: original.tools,
            schedule: original.schedule,
            scheduleRule: original.scheduleRule,
            requiresApproval: original.requiresApproval,
            isEnabled: false
        )
        cards.insert(copy, at: 0)
        save()
        return copy.id
    }

    func delete(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) {
            cards.remove(at: index)
        }
        save()
    }

    func delete(_ id: UUID) {
        cards.removeAll { $0.id == id }
        favoriteIDs.remove(id)
        saveFavorites()
        save()
    }

    func isFavorite(_ id: UUID) -> Bool {
        favoriteIDs.contains(id)
    }

    func toggleFavorite(_ id: UUID) {
        if favoriteIDs.contains(id) {
            favoriteIDs.remove(id)
        } else {
            favoriteIDs.insert(id)
        }
        saveFavorites()
    }

    func toggleEnabled(for id: UUID) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[index].isEnabled.toggle()
        save()
    }

    func clearSchedule(for id: UUID) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[index].schedule = nil
        cards[index].scheduleRule = nil
        save()
    }

    func recordRun(_ run: AgentRun, for id: UUID) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[index].runs.insert(run, at: 0)
        cards[index].runs = Array(cards[index].runs.prefix(50))
        save()
    }

    func runSession(for cardID: UUID) -> AgentRunSession? {
        runSessions[cardID]
    }

    func runAgent(card: AgentCard, input: String) async {
        guard runSessions[card.id]?.isRunning != true else { return }
        let startedAt = Date()
        let effectiveInput = input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? card.summary
            : input.trimmingCharacters(in: .whitespacesAndNewlines)
        runSessions[card.id] = AgentRunSession(
            timeline: [
                AgentRunStep(title: "理解任务", detail: "已读取卡片指令和本次输入", status: .completed),
                AgentRunStep(title: "千问处理", detail: "正在生成结果", status: .running),
            ]
        )

        do {
            runSessions[card.id]?.progress = card.tools.contains(.webSearch)
                ? "千问正在联网搜索并整理资料…"
                : "千问正在处理任务…"
            let response = try await AgentAPIClient.shared.run(
                card: card,
                input: effectiveInput,
                memories: memories(for: card.id)
            )
            runSessions[card.id]?.progress = "正在执行已授权工具…"

            let provisionalRunID = UUID()
            let allRequests = response.toolRequests ?? response.pendingActions.map {
                ToolRequest.legacy(action: $0, runID: provisionalRunID, input: effectiveInput, result: response.result)
            }
            let automaticRequests = allRequests.filter {
                ToolRegistry.shared.definition(for: $0)?.allowsBackgroundExecution == true
            }
            let confirmationRequests = allRequests.filter {
                ToolRegistry.shared.definition(for: $0)?.requiresConfirmation == true
            }
            let execution = await AgentToolExecutor.shared.execute(
                requests: automaticRequests,
                card: card,
                input: effectiveInput,
                result: response.result
            )
            let timeline = Self.completedTimeline(
                usedTools: response.usedTools,
                pendingRequests: confirmationRequests,
                completedActions: execution.completedActions,
                failedActions: execution.failedActions
            )
            let summary = response.result.replacingOccurrences(of: "\n", with: " ").prefix(60)
            let savedRun = AgentRun(
                id: provisionalRunID,
                input: effectiveInput,
                summary: String(summary),
                result: response.result,
                sources: response.sources,
                pendingActions: confirmationRequests.map(\.action),
                toolRequests: confirmationRequests,
                usedTools: response.usedTools,
                totalTokens: response.usage?.totalTokens,
                artifacts: execution.artifacts,
                completedActions: execution.completedActions,
                steps: timeline,
                durationSeconds: Date().timeIntervalSince(startedAt)
            )
            recordRun(savedRun, for: card.id)
            runSessions[card.id] = AgentRunSession(
                state: .completed,
                progress: "运行完成",
                result: response.result,
                sources: response.sources,
                pendingActions: confirmationRequests.map(\.action),
                usage: response.usage,
                artifacts: execution.artifacts,
                timeline: timeline,
                toolMessage: execution.messages.isEmpty ? nil : execution.messages.joined(separator: " ")
            )
        } catch {
            let message = error.localizedDescription
            let timeline = (runSessions[card.id]?.timeline ?? []).map {
                $0.status == .running ? $0.updating(status: .failed, detail: message) : $0
            }
            recordRun(AgentRun(
                input: effectiveInput,
                summary: "运行失败",
                steps: timeline,
                durationSeconds: Date().timeIntervalSince(startedAt),
                succeeded: false,
                errorMessage: message
            ), for: card.id)
            runSessions[card.id] = AgentRunSession(
                state: .failed,
                progress: "运行失败",
                timeline: timeline,
                errorMessage: message
            )
        }
    }

    private static func completedTimeline(
        usedTools: [String],
        pendingRequests: [ToolRequest],
        completedActions: [String],
        failedActions: [String]
    ) -> [AgentRunStep] {
        var steps = [AgentRunStep(title: "理解任务", detail: "已读取卡片指令和本次输入", status: .completed)]
        if usedTools.contains(AgentTool.webSearch.name) {
            steps.append(AgentRunStep(title: "网页搜索", detail: "已搜索并整理公开网页", status: .completed))
        }
        steps.append(AgentRunStep(title: "千问处理", detail: "模型结果已生成", status: .completed))
        steps.append(contentsOf: completedActions.map {
            AgentRunStep(title: $0, detail: "已自动执行", actionName: $0, status: .completed)
        })
        steps.append(contentsOf: failedActions.map {
            AgentRunStep(title: $0, detail: "自动执行失败，请检查系统权限", actionName: $0, status: .failed)
        })
        steps.append(AgentRunStep(title: "保存结果", detail: "运行记录已保存在本机", status: .completed))
        steps.append(contentsOf: pendingRequests.map {
            AgentRunStep(title: $0.action, detail: "等待你的确认", actionName: $0.action, status: .pending)
        })
        return steps
    }

    func updateRun(_ run: AgentRun, for cardID: UUID) {
        guard
            let cardIndex = cards.firstIndex(where: { $0.id == cardID }),
            let runIndex = cards[cardIndex].runs.firstIndex(where: { $0.id == run.id })
        else { return }
        cards[cardIndex].runs[runIndex] = run
        save()
    }

    func rejectPendingAction(_ item: AgentPendingAction) {
        guard
            let card = card(with: item.cardID),
            let run = card.runs.first(where: { $0.id == item.runID })
        else { return }
        updateRun(run.rejectingToolRequest(item.request), for: item.cardID)
    }

    func card(with id: UUID) -> AgentCard? {
        cards.first(where: { $0.id == id })
    }

    func replaceAll(with cloudCards: [AgentCard]) {
        guard cards != cloudCards else { return }
        cards = cloudCards
        save()
    }

    func renameGeneratedFile(_ item: AgentGeneratedFile, to proposedName: String) throws {
        let cleanName = proposedName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !cleanName.isEmpty else { throw AgentStoreError.invalidFileName }
        let currentURL = item.artifact.fileURL
        let extensionName = currentURL.pathExtension
        let requestedExtension = URL(fileURLWithPath: cleanName).pathExtension
        let finalName = requestedExtension.isEmpty && !extensionName.isEmpty
            ? "\(cleanName).\(extensionName)"
            : cleanName
        guard finalName != ".", finalName != "..", !finalName.contains("..") else {
            throw AgentStoreError.invalidFileName
        }
        let newRelativePath = (item.artifact.relativePath as NSString)
            .deletingLastPathComponent + "/" + finalName
        let destination = currentURL.deletingLastPathComponent().appendingPathComponent(finalName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw AgentStoreError.fileAlreadyExists
        }
        try FileManager.default.moveItem(at: currentURL, to: destination)
        guard let cardIndex = cards.firstIndex(where: { $0.id == item.cardID }),
              let runIndex = cards[cardIndex].runs.firstIndex(where: { $0.id == item.runID }) else {
            try? FileManager.default.moveItem(at: destination, to: currentURL)
            throw AgentStoreError.missingRun
        }
        var artifacts = cards[cardIndex].runs[runIndex].artifacts ?? []
        guard let artifactIndex = artifacts.firstIndex(where: { $0.id == item.artifact.id }) else {
            try? FileManager.default.moveItem(at: destination, to: currentURL)
            throw AgentStoreError.missingRun
        }
        artifacts[artifactIndex] = item.artifact.renamed(name: finalName, relativePath: newRelativePath)
        cards[cardIndex].runs[runIndex] = cards[cardIndex].runs[runIndex].replacingArtifacts(artifacts)
        do {
            try saveThrowing()
        } catch {
            try? FileManager.default.moveItem(at: destination, to: currentURL)
            throw error
        }
    }

    func deleteGeneratedFile(_ item: AgentGeneratedFile) throws {
        let url = item.artifact.fileURL
        let backupData = try? Data(contentsOf: url)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        guard let cardIndex = cards.firstIndex(where: { $0.id == item.cardID }),
              let runIndex = cards[cardIndex].runs.firstIndex(where: { $0.id == item.runID }) else {
            return
        }
        let oldRun = cards[cardIndex].runs[runIndex]
        let artifacts = (oldRun.artifacts ?? []).filter { $0.id != item.artifact.id }
        cards[cardIndex].runs[runIndex] = oldRun.replacingArtifacts(artifacts)
        do {
            try saveThrowing()
        } catch {
            cards[cardIndex].runs[runIndex] = oldRun
            if let backupData { try? backupData.write(to: url, options: .atomic) }
            throw error
        }
    }

    func replaceLocalData(cards newCards: [AgentCard], memories newMemories: [AgentMemory], memoryEnabled: Bool) throws {
        let oldCards = cards
        let oldMemories = memories
        let oldEnabled = self.memoryEnabled
        do {
            let cardData = try JSONEncoder().encode(newCards)
            let memoryData = try JSONEncoder().encode(newMemories)
            try cardData.write(to: saveURL, options: .atomic)
            do {
                try memoryData.write(to: memoryURL, options: .atomic)
            } catch {
                if let oldCardData = try? JSONEncoder().encode(oldCards) {
                    try? oldCardData.write(to: saveURL, options: .atomic)
                }
                throw error
            }
            cards = newCards
            memories = newMemories
            self.memoryEnabled = memoryEnabled
        } catch {
            cards = oldCards
            memories = oldMemories
            self.memoryEnabled = oldEnabled
            throw error
        }
    }

    func deleteAllLocalData() throws {
        try replaceLocalData(cards: [], memories: [], memoryEnabled: false)
        let exports = saveURL.deletingLastPathComponent().appendingPathComponent("AgentDeck Exports", isDirectory: true)
        if FileManager.default.fileExists(atPath: exports.path) {
            try FileManager.default.removeItem(at: exports)
        }
    }

    private func load() {
        guard
            let data = try? Data(contentsOf: saveURL),
            let decoded = try? JSONDecoder().decode([AgentCard].self, from: data)
        else {
            cards = Self.sampleCards
            save()
            return
        }
        cards = decoded
    }

    private func loadMemories() {
        guard let data = try? Data(contentsOf: memoryURL),
              let decoded = try? JSONDecoder().decode([AgentMemory].self, from: data) else {
            memories = []
            return
        }
        memories = decoded
    }

    private func save() {
        try? saveThrowing()
    }

    private func saveThrowing() throws {
        let data = try JSONEncoder().encode(cards)
        try data.write(to: saveURL, options: .atomic)
    }

    private func saveMemories() {
        guard let data = try? JSONEncoder().encode(memories) else { return }
        try? data.write(to: memoryURL, options: .atomic)
    }

    private func saveFavorites() {
        defaults.set(favoriteIDs.map(\.uuidString).sorted(), forKey: favoriteIDsKey)
    }

    private static let sampleCards: [AgentCard] = [
        AgentCard(
            name: "Agent 定时任务管理",
            summary: "集中查看、启停和调整所有自动任务。",
            instructions: "检查所有 Agent 的执行状态，优先提示失败和需要确认的任务。",
            category: .automation,
            theme: .lavender,
            tools: [.notifications, .files],
            schedule: "持续监测"
        ),
        AgentCard(
            name: "AI 产品早报",
            summary: "每天筛选 5 条值得关注的 AI 产品新闻。",
            instructions: "搜索过去 24 小时的海外 AI 产品新闻，去重后选出最重要的 5 条，用中文生成简洁摘要。",
            category: .research,
            theme: .acid,
            tools: [.webSearch, .summarize, .notifications],
            schedule: "每天 09:00",
            requiresApproval: false,
            runs: [AgentRun(summary: "已生成今日 5 条 AI 产品摘要")]
        ),
        AgentCard(
            name: "AI 播客生成",
            summary: "从一个主题生成提纲、文稿和播客素材。",
            instructions: "围绕用户主题研究资料，生成结构清楚、自然口语化的播客文稿。",
            category: .creation,
            theme: .cobalt,
            tools: [.webSearch, .summarize, .files]
        ),
        AgentCard(
            name: "长期设定",
            summary: "保存偏好和重要背景，让其他 Agent 更懂你。",
            instructions: "仅记录用户明确要求长期保存的信息，并允许用户随时查看和删除。",
            category: .memory,
            theme: .coral,
            tools: [.files],
            requiresApproval: true
        )
    ]
}

enum AgentStoreError: LocalizedError {
    case invalidFileName
    case fileAlreadyExists
    case missingRun

    var errorDescription: String? {
        switch self {
        case .invalidFileName: "文件名不能为空。"
        case .fileAlreadyExists: "同名文件已经存在。"
        case .missingRun: "找不到这个文件对应的运行记录。"
        }
    }
}
