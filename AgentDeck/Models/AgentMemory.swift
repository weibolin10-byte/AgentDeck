import Foundation

struct AgentMemory: Codable, Hashable, Identifiable {
    let id: UUID
    var content: String
    let source: String
    let createdAt: Date
    var agentIDs: [UUID]

    init(
        id: UUID = UUID(),
        content: String,
        source: String = "由你手动添加",
        createdAt: Date = .now,
        agentIDs: [UUID]
    ) {
        self.id = id
        self.content = content
        self.source = source
        self.createdAt = createdAt
        self.agentIDs = agentIDs
    }
}

struct AgentGeneratedFile: Identifiable, Hashable {
    var id: UUID { artifact.id }
    let artifact: AgentArtifact
    let cardID: UUID
    let runID: UUID
    let cardName: String
    let createdAt: Date

    var exists: Bool { FileManager.default.fileExists(atPath: artifact.fileURL.path) }

    var size: Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: artifact.fileURL.path),
              let number = attributes[.size] as? NSNumber else { return 0 }
        return number.int64Value
    }
}
