import CryptoKit
import Foundation

struct AgentDeckBackup: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let appVersion: String
    let cards: [AgentCard]
    let memories: [AgentMemory]
    let memoryEnabled: Bool
    let files: [BackupFile]
}

struct BackupFile: Codable, Hashable {
    let relativePath: String
    let contentBase64: String
    let sha256: String
}

struct BackupPreview: Identifiable {
    let id = UUID()
    let backup: AgentDeckBackup
    let cardConflicts: Int
    let memoryConflicts: Int
    let fileConflicts: Int

    var summary: String {
        "\(backup.cards.count) 张卡片、\(backup.memories.count) 条记忆、\(backup.files.count) 个文件"
    }
}

enum BackupImportPolicy: Equatable {
    case mergeKeepCurrent
    case replaceAll
}

@MainActor
enum BackupService {
    static func runIsolatedSelfTests() throws {
        let identifier = UUID().uuidString
        let sourceName = "backup-selftest-source-\(identifier).json"
        let targetName = "backup-selftest-target-\(identifier).json"
        let suiteName = "com.berlinwei.agentdeck.backup-selftest.\(identifier)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { throw BackupError.corrupted }
        let source = AgentStore(filename: sourceName, defaults: defaults)
        let target = AgentStore(filename: targetName, defaults: defaults)
        let documents = documentsURL
        defer {
            for name in [sourceName, targetName] {
                let url = documents.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: url)
                let base = url.deletingPathExtension().lastPathComponent
                try? FileManager.default.removeItem(at: documents.appendingPathComponent("\(base)-memories.json"))
            }
            defaults.removePersistentDomain(forName: suiteName)
        }

        source.addMemory(content: "偏好简洁中文", agentIDs: [source.cards[0].id])
        source.memoryEnabled = true
        let exportURL = try export(store: source)
        defer { try? FileManager.default.removeItem(at: exportURL) }
        let data = try Data(contentsOf: exportURL)

        try target.replaceLocalData(cards: [], memories: [], memoryEnabled: false)
        let firstPreview = try preview(data: data, store: target)
        try restore(firstPreview, policy: .replaceAll, store: target)
        guard target.cards == source.cards,
              target.memories == source.memories,
              target.memoryEnabled else { throw BackupError.selfTestFailed }

        let beforeDuplicate = (target.cards.count, target.memories.count)
        let duplicatePreview = try preview(data: data, store: target)
        try restore(duplicatePreview, policy: .mergeKeepCurrent, store: target)
        guard target.cards.count == beforeDuplicate.0,
              target.memories.count == beforeDuplicate.1 else { throw BackupError.selfTestFailed }

        var corrupted = data
        if !corrupted.isEmpty { corrupted.removeLast() }
        do {
            _ = try preview(data: corrupted, store: target)
            throw BackupError.selfTestFailed
        } catch BackupError.corrupted {
            // Expected: invalid input was rejected before mutating the target store.
        }
        guard target.cards == source.cards else { throw BackupError.selfTestFailed }
    }

    static func export(store: AgentStore) throws -> URL {
        var exportedPaths: Set<String> = []
        let files = try store.generatedFiles.compactMap { item -> BackupFile? in
            guard item.exists else { return nil }
            guard exportedPaths.insert(item.artifact.relativePath).inserted else { return nil }
            let data = try Data(contentsOf: item.artifact.fileURL)
            guard !containsCredential(in: data) else { throw BackupError.sensitiveContent }
            return BackupFile(
                relativePath: item.artifact.relativePath,
                contentBase64: data.base64EncodedString(),
                sha256: hash(data)
            )
        }
        let backup = AgentDeckBackup(
            schemaVersion: 2,
            exportedAt: .now,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
            cards: store.cards,
            memories: store.memories,
            memoryEnabled: store.memoryEnabled,
            files: files
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        guard !containsCredential(in: data) else { throw BackupError.sensitiveContent }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentDeck Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = directory.appendingPathComponent("AgentDeck-\(formatter.string(from: .now)).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func preview(data: Data, store: AgentStore) throws -> BackupPreview {
        guard data.count <= 50 * 1_024 * 1_024 else { throw BackupError.tooLarge }
        let backup: AgentDeckBackup
        do { backup = try JSONDecoder().decode(AgentDeckBackup.self, from: data) }
        catch { throw BackupError.corrupted }
        guard backup.schemaVersion == 2 else { throw BackupError.unsupportedVersion }
        try validate(backup)
        let cardIDs = Set(store.cards.map(\.id))
        let memoryIDs = Set(store.memories.map(\.id))
        var existingFiles: [String: String] = [:]
        for item in store.generatedFiles where item.exists {
            guard let data = try? Data(contentsOf: item.artifact.fileURL) else { continue }
            existingFiles[item.artifact.relativePath] = hash(data)
        }
        return BackupPreview(
            backup: backup,
            cardConflicts: backup.cards.filter { cardIDs.contains($0.id) }.count,
            memoryConflicts: backup.memories.filter { memoryIDs.contains($0.id) }.count,
            fileConflicts: backup.files.filter {
                guard let existing = existingFiles[$0.relativePath] else { return false }
                return existing != $0.sha256
            }.count
        )
    }

    static func restore(_ preview: BackupPreview, policy: BackupImportPolicy, store: AgentStore) throws {
        let backup = preview.backup
        try validate(backup)
        let acceptedCards: [AgentCard]
        let acceptedMemories: [AgentMemory]
        let finalCards: [AgentCard]
        let finalMemories: [AgentMemory]

        switch policy {
        case .replaceAll:
            acceptedCards = backup.cards
            acceptedMemories = backup.memories
            finalCards = backup.cards
            finalMemories = backup.memories
        case .mergeKeepCurrent:
            let existingCardIDs = Set(store.cards.map(\.id))
            let existingMemoryIDs = Set(store.memories.map(\.id))
            let conflictingPaths = Set(backup.files.compactMap { file -> String? in
                let url = documentsURL.appendingPathComponent(file.relativePath)
                guard FileManager.default.fileExists(atPath: url.path),
                      let data = try? Data(contentsOf: url), hash(data) != file.sha256 else { return nil }
                return file.relativePath
            })
            acceptedCards = backup.cards.filter { card in
                !existingCardIDs.contains(card.id)
                    && !card.runs.flatMap { $0.artifacts ?? [] }.contains { conflictingPaths.contains($0.relativePath) }
            }
            acceptedMemories = backup.memories.filter { !existingMemoryIDs.contains($0.id) }
            finalCards = store.cards + acceptedCards
            finalMemories = store.memories + acceptedMemories
        }

        let acceptedPaths = Set(acceptedCards.flatMap { card in
            card.runs.flatMap { ($0.artifacts ?? []).map(\.relativePath) }
        })
        let filesToWrite = backup.files.filter { policy == .replaceAll || acceptedPaths.contains($0.relativePath) }
        var originalFiles: [URL: Data] = [:]
        var createdFiles: [URL] = []

        do {
            for file in filesToWrite {
                guard let data = Data(base64Encoded: file.contentBase64), hash(data) == file.sha256 else {
                    throw BackupError.corrupted
                }
                let url = documentsURL.appendingPathComponent(file.relativePath)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: url.path) {
                    originalFiles[url] = try Data(contentsOf: url)
                } else {
                    createdFiles.append(url)
                }
                try data.write(to: url, options: .atomic)
            }
            try store.replaceLocalData(
                cards: finalCards,
                memories: finalMemories,
                memoryEnabled: policy == .replaceAll ? backup.memoryEnabled : store.memoryEnabled
            )
        } catch {
            for url in createdFiles { try? FileManager.default.removeItem(at: url) }
            for (url, data) in originalFiles { try? data.write(to: url, options: .atomic) }
            throw error
        }
    }

    private static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    private static func validate(_ backup: AgentDeckBackup) throws {
        guard Set(backup.cards.map(\.id)).count == backup.cards.count,
              Set(backup.memories.map(\.id)).count == backup.memories.count,
              Set(backup.files.map(\.relativePath)).count == backup.files.count else {
            throw BackupError.duplicateIDs
        }
        for file in backup.files {
            let path = file.relativePath
            guard path.hasPrefix("AgentDeck Exports/"),
                  !path.contains(".."),
                  !path.hasPrefix("/") else { throw BackupError.unsafePath }
            guard let data = Data(base64Encoded: file.contentBase64), hash(data) == file.sha256 else {
                throw BackupError.corrupted
            }
        }
        for artifact in backup.cards.flatMap({ card in
            card.runs.flatMap { $0.artifacts ?? [] }
        }) {
            let path = artifact.relativePath
            guard path.hasPrefix("AgentDeck Exports/"),
                  !path.contains(".."),
                  !path.hasPrefix("/") else { throw BackupError.unsafePath }
        }
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func containsCredential(in data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return true }
        let patterns = [
            #"sk-[A-Za-z0-9._-]{12,}"#,
            #"Bearer\s+[A-Za-z0-9._-]{12,}"#,
            #"(?i)(access|refresh|api)[_-]?token\s*[:=]\s*[A-Za-z0-9._-]{12,}"#
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }
}

enum BackupError: LocalizedError {
    case tooLarge
    case corrupted
    case unsupportedVersion
    case duplicateIDs
    case unsafePath
    case sensitiveContent
    case selfTestFailed

    var errorDescription: String? {
        switch self {
        case .tooLarge: "备份文件超过 50 MB，无法安全导入。"
        case .corrupted: "备份文件损坏或内容校验失败。"
        case .unsupportedVersion: "这个备份版本暂不支持。"
        case .duplicateIDs: "备份中存在重复卡片或记忆 ID。"
        case .unsafePath: "备份包含不安全的文件路径，已阻止导入。"
        case .sensitiveContent: "检测到疑似 API Key 或 Token。为防止泄露，本次导出已停止。"
        case .selfTestFailed: "备份隔离自检未通过。"
        }
    }
}
