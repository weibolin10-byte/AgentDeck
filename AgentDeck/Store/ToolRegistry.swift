import Foundation
import Security

enum ToolExecutorKind: String, Codable {
    case model
    case device
    case shortcut
}

struct ToolParameterDefinition: Hashable {
    let key: String
    let title: String
    let required: Bool
    let editable: Bool
    let maxLength: Int?
}

struct ToolDefinition: Identifiable, Hashable {
    var id: String { type }
    let type: String
    let name: String
    let systemImage: String
    let permissionScope: String
    let riskLevel: ToolRiskLevel
    let requiresConfirmation: Bool
    let executor: ToolExecutorKind
    let parameters: [ToolParameterDefinition]

    func parameter(_ key: String) -> ToolParameterDefinition? {
        parameters.first { $0.key == key }
    }

    var allowsBackgroundExecution: Bool {
        riskLevel == .low && !requiresConfirmation && executor == .device
    }
}

struct ToolRegistry {
    static let shared = ToolRegistry()

    let definitions: [ToolDefinition] = [
        ToolDefinition(type: "web_search", name: "网页搜索", systemImage: "globe", permissionScope: "公开网络", riskLevel: .low, requiresConfirmation: false, executor: .model, parameters: [
            .init(key: "query", title: "搜索内容", required: true, editable: true, maxLength: 2_000)
        ]),
        ToolDefinition(type: "summarize", name: "内容总结", systemImage: "text.alignleft", permissionScope: "无需系统权限", riskLevel: .low, requiresConfirmation: false, executor: .model, parameters: [
            .init(key: "content", title: "待总结内容", required: true, editable: false, maxLength: nil)
        ]),
        ToolDefinition(type: "notification.create", name: "通知", systemImage: "bell.badge", permissionScope: "通知", riskLevel: .low, requiresConfirmation: false, executor: .device, parameters: [
            .init(key: "title", title: "标题", required: true, editable: true, maxLength: 120),
            .init(key: "body", title: "内容", required: true, editable: true, maxLength: 500)
        ]),
        ToolDefinition(type: "file.create", name: "文件", systemImage: "doc.text", permissionScope: "App 本地文件", riskLevel: .low, requiresConfirmation: false, executor: .device, parameters: [
            .init(key: "fileName", title: "文件名", required: true, editable: true, maxLength: 120),
            .init(key: "content", title: "写入内容", required: true, editable: false, maxLength: nil),
            .init(key: "target", title: "保存位置", required: true, editable: false, maxLength: nil)
        ]),
        ToolDefinition(type: "calendar.create_event", name: "日历", systemImage: "calendar.badge.plus", permissionScope: "日历·仅写入", riskLevel: .medium, requiresConfirmation: true, executor: .device, parameters: [
            .init(key: "title", title: "标题", required: true, editable: true, maxLength: 120),
            .init(key: "startDate", title: "开始时间", required: true, editable: true, maxLength: nil),
            .init(key: "durationMinutes", title: "时长（分钟）", required: true, editable: true, maxLength: 4),
            .init(key: "notes", title: "备注", required: false, editable: true, maxLength: 2_000),
            .init(key: "target", title: "目标日历", required: true, editable: false, maxLength: nil)
        ]),
        ToolDefinition(type: "reminder.create", name: "提醒事项", systemImage: "checklist", permissionScope: "提醒事项·写入", riskLevel: .medium, requiresConfirmation: true, executor: .device, parameters: [
            .init(key: "title", title: "标题", required: true, editable: true, maxLength: 120),
            .init(key: "dueDate", title: "提醒时间", required: true, editable: true, maxLength: nil),
            .init(key: "notes", title: "备注", required: false, editable: true, maxLength: 2_000),
            .init(key: "target", title: "目标列表", required: true, editable: false, maxLength: nil)
        ]),
        ToolDefinition(type: "shortcut.run", name: "快捷指令", systemImage: "square.stack.3d.up.fill", permissionScope: "Apple 快捷指令", riskLevel: .medium, requiresConfirmation: true, executor: .shortcut, parameters: [
            .init(key: "shortcutName", title: "快捷指令名称", required: true, editable: true, maxLength: 120),
            .init(key: "input", title: "传入内容", required: true, editable: false, maxLength: nil)
        ])
    ]

    func definition(for type: String) -> ToolDefinition? {
        definitions.first { $0.type == type }
    }

    func definition(for request: ToolRequest) -> ToolDefinition? {
        definition(for: request.toolType)
    }

    func applyingEdits(_ edits: [String: String], to request: ToolRequest) throws -> ToolRequest {
        let definition = try validateScope(of: request)
        var parameters = request.parameters
        for (key, value) in edits {
            guard request.editableParameters.contains(key),
                  let parameter = definition.parameter(key),
                  parameter.editable else {
                throw ToolRegistryError.scopeExpansion
            }
            let cleanValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if parameter.required && cleanValue.isEmpty { throw ToolRegistryError.required(parameter.title) }
            if let maxLength = parameter.maxLength, cleanValue.count > maxLength {
                throw ToolRegistryError.tooLong(parameter.title, maxLength)
            }
            parameters[key] = cleanValue
        }
        return ToolRequest(
            id: request.id,
            toolType: request.toolType,
            action: request.action,
            parameters: parameters,
            riskLevel: request.riskLevel,
            previewText: request.previewText,
            idempotencyKey: request.idempotencyKey,
            createdAt: request.createdAt,
            editableParameters: request.editableParameters
        )
    }

    @discardableResult
    func validateScope(of request: ToolRequest) throws -> ToolDefinition {
        guard let definition = definition(for: request) else { throw ToolRegistryError.unknownTool }
        let allowedKeys = Set(definition.parameters.map(\.key))
        guard Set(request.parameters.keys).isSubset(of: allowedKeys),
              Set(request.editableParameters).isSubset(of: allowedKeys) else {
            throw ToolRegistryError.scopeExpansion
        }
        for parameter in definition.parameters where parameter.required {
            guard let value = request.parameters[parameter.key],
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolRegistryError.required(parameter.title)
            }
        }
        for parameter in definition.parameters {
            if let maxLength = parameter.maxLength,
               let value = request.parameters[parameter.key],
               value.count > maxLength {
                throw ToolRegistryError.tooLong(parameter.title, maxLength)
            }
        }
        return definition
    }
}

enum ToolRegistryError: LocalizedError {
    case unknownTool
    case scopeExpansion
    case required(String)
    case tooLong(String, Int)

    var errorDescription: String? {
        switch self {
        case .unknownTool: "此工具尚未注册，不能执行。"
        case .scopeExpansion: "模型请求了未授权的参数修改，已阻止执行。"
        case .required(let title): "“\(title)”不能为空。"
        case .tooLong(let title, let length): "“\(title)”不能超过 \(length) 个字符。"
        }
    }
}

struct ConnectorAuthorization: Codable, Hashable {
    let connectorID: String
    let scopes: [String]
    let expiresAt: Date?
}

struct ConnectorCredential: Codable {
    let accessToken: String
    let refreshToken: String?
    let authorization: ConnectorAuthorization
}

protocol OAuthConnectorAdapter {
    var connectorID: String { get }
    var requestedScopes: [String] { get }
    func refresh(_ credential: ConnectorCredential) async throws -> ConnectorCredential
    func revoke(_ credential: ConnectorCredential) async throws
}

actor ConnectorCredentialStore {
    static let shared = ConnectorCredentialStore()
    private let service = "com.berlinwei.agentdeck.connectors"

    func store(token: String, connectorID: String) throws {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: connectorID
        ]
        SecItemDelete(query as CFDictionary)
        var addition = query
        addition[kSecValueData as String] = data
        addition[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(addition as CFDictionary, nil)
        guard status == errSecSuccess else { throw ConnectorCredentialError.keychain(status) }
    }

    func store(_ credential: ConnectorCredential) throws {
        let data = try JSONEncoder().encode(credential)
        guard let value = String(data: data, encoding: .utf8) else {
            throw ConnectorCredentialError.encoding
        }
        try store(token: value, connectorID: credential.authorization.connectorID)
    }

    func credential(connectorID: String) throws -> ConnectorCredential? {
        guard let value = try token(connectorID: connectorID),
              let data = value.data(using: .utf8) else { return nil }
        return try JSONDecoder().decode(ConnectorCredential.self, from: data)
    }

    func token(connectorID: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: connectorID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw ConnectorCredentialError.keychain(status)
        }
        return String(data: data, encoding: .utf8)
    }

    func revoke(connectorID: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: connectorID
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ConnectorCredentialError.keychain(status)
        }
    }

    func revokeAll() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ConnectorCredentialError.keychain(status)
        }
    }
}

enum ConnectorCredentialError: LocalizedError {
    case keychain(OSStatus)
    case encoding

    var errorDescription: String? {
        switch self {
        case .keychain: "无法安全访问连接器凭据。"
        case .encoding: "无法安全编码连接器凭据。"
        }
    }
}
