import Foundation

actor AgentAPIClient {
    static let shared = AgentAPIClient()

    private let fixedBaseURL: URL?
    private let bundledBaseURL: URL
    private let session: URLSession

    init(
        baseURL: URL? = nil,
        session: URLSession = .shared
    ) {
        let configuredURL = Bundle.main.object(
            forInfoDictionaryKey: "AGENT_API_BASE_URL"
        ) as? String
        self.fixedBaseURL = baseURL
        self.bundledBaseURL = configuredURL.flatMap(URL.init(string:))
            ?? URL(string: "http://127.0.0.1:8787")!
        self.session = session
    }

    private var baseURL: URL {
        fixedBaseURL ?? AgentServiceConfiguration.currentURL(fallback: bundledBaseURL)
    }

    func createDraft(for request: String) async throws -> AgentDraftResponse {
        try await post(
            path: "/v1/agents/draft",
            body: DraftRequest(request: request),
            response: AgentDraftResponse.self
        )
    }

    func run(
        card: AgentCard,
        input: String = "",
        memories: [AgentMemory] = []
    ) async throws -> AgentRunResponse {
        try await post(
            path: "/v1/agents/run",
            body: RunRequest(card: card, input: input, memories: memories),
            response: AgentRunResponse.self
        )
    }

    func health(at candidateURL: URL? = nil) async throws -> AgentServiceHealth {
        let candidates = candidateURL.map { [$0] }
            ?? AgentServiceConfiguration.candidateURLs(fallback: bundledBaseURL)
        var lastError: Error = AgentAPIError.invalidConfiguration
        for candidate in candidates {
            guard let url = URL(string: "/health", relativeTo: candidate) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard
                    let httpResponse = response as? HTTPURLResponse,
                    (200..<300).contains(httpResponse.statusCode)
                else { throw AgentAPIError.invalidResponse }
                return try JSONDecoder().decode(AgentServiceHealth.self, from: data)
            } catch {
                lastError = error
            }
        }
        if let error = lastError as? AgentAPIError { throw error }
        if let error = lastError as? URLError { throw AgentAPIError.network(error) }
        throw AgentAPIError.decoding(lastError)
    }

    func diagnostics(at candidateURL: URL? = nil) async throws -> AgentServiceDiagnostics {
        guard let url = URL(string: "/diagnostics", relativeTo: candidateURL ?? baseURL) else {
            throw AgentAPIError.invalidConfiguration
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode)
            else { throw AgentAPIError.invalidResponse }
            return try JSONDecoder().decode(AgentServiceDiagnostics.self, from: data)
        } catch let error as AgentAPIError {
            throw error
        } catch let error as URLError {
            throw AgentAPIError.network(error)
        } catch {
            throw AgentAPIError.decoding(error)
        }
    }

    func registerDevice(deviceID: String, deviceName: String) async throws -> DeviceRegistration {
        try await post(
            path: "/v1/account/device",
            body: DeviceRegistrationRequest(deviceId: deviceID, deviceName: deviceName),
            response: DeviceRegistration.self
        )
    }

    func cloudSnapshot(syncToken: String) async throws -> CloudSnapshot {
        try await request(
            path: "/v1/sync/cards",
            method: "GET",
            syncToken: syncToken,
            body: Optional<EmptyRequest>.none,
            response: CloudSnapshot.self
        )
    }

    func uploadCards(
        _ cards: [AgentCard],
        baseVersion: Int,
        syncToken: String
    ) async throws -> CloudSyncResponse {
        try await request(
            path: "/v1/sync/cards",
            method: "PUT",
            syncToken: syncToken,
            body: CloudUploadRequest(cards: cards, baseVersion: baseVersion),
            response: CloudSyncResponse.self
        )
    }

    func linkAppleAccount(
        identityToken: String,
        nonce: String,
        displayName: String?,
        syncToken: String
    ) async throws -> AppleAccountLinkResponse {
        try await request(
            path: "/v1/account/apple",
            method: "POST",
            syncToken: syncToken,
            body: AppleAccountLinkRequest(
                identityToken: identityToken,
                nonce: nonce,
                displayName: displayName
            ),
            response: AppleAccountLinkResponse.self
        )
    }

    func registerPushToken(_ deviceToken: String, syncToken: String) async throws {
        let _: PushRegistrationResponse = try await request(
            path: "/v1/account/push-token",
            method: "PUT",
            syncToken: syncToken,
            body: PushRegistrationRequest(
                deviceToken: deviceToken,
                environment: "development"
            ),
            response: PushRegistrationResponse.self
        )
    }

    private func post<Body: Encodable, Response: Decodable>(
        path: String,
        body: Body,
        response: Response.Type
    ) async throws -> Response {
        try await request(
            path: path,
            method: "POST",
            syncToken: nil,
            body: body,
            response: response
        )
    }

    private func request<Body: Encodable, Response: Decodable>(
        path: String,
        method: String,
        syncToken: String?,
        body: Body?,
        response: Response.Type
    ) async throws -> Response {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw AgentAPIError.invalidConfiguration
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 95
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let syncToken {
            request.setValue(syncToken, forHTTPHeaderField: "X-AgentDeck-Sync-Token")
        }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
        }

        do {
            let (data, urlResponse) = try await session.data(for: request)
            guard let httpResponse = urlResponse as? HTTPURLResponse else {
                throw AgentAPIError.invalidResponse
            }

            guard (200..<300).contains(httpResponse.statusCode) else {
                let envelope = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data)
                throw AgentAPIError.server(
                    envelope?.error.message ?? "服务返回错误（\(httpResponse.statusCode)）"
                )
            }

            return try JSONDecoder().decode(Response.self, from: data)
        } catch let error as AgentAPIError {
            throw error
        } catch let error as URLError {
            throw AgentAPIError.network(error)
        } catch {
            throw AgentAPIError.decoding(error)
        }
    }
}

enum AgentServiceConfiguration {
    static let overrideKey = "agent.api.baseURL"

    static func currentURL(fallback: URL) -> URL {
        guard
            let value = UserDefaults.standard.string(forKey: overrideKey),
            let url = URL(string: value),
            !value.isEmpty
        else { return fallback }
        return url
    }

    static func candidateURLs(fallback: URL) -> [URL] {
        var candidates: [URL] = []
        if let value = UserDefaults.standard.string(forKey: overrideKey),
           let override = URL(string: value) {
            candidates.append(override)
        }
        if !candidates.contains(fallback) { candidates.append(fallback) }
        return candidates
    }

    static func normalizedURL(from input: String) -> URL? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") { value = "http://\(value)" }
        guard var components = URLComponents(string: value), components.host != nil else {
            return nil
        }
        if components.port == nil { components.port = 8787 }
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }
}

struct AgentDraftResponse: Decodable {
    let name: String
    let summary: String
    let instructions: String
    let category: String
    let theme: String
    let tools: [String]
    let schedule: String?
    let requiresApproval: Bool
    let model: String?
}

struct AgentRunResponse: Decodable {
    let result: String
    let sources: [AgentResultSource]
    let usedTools: [String]
    let pendingActions: [String]
    let toolRequests: [ToolRequest]?
    let responseId: String?
    let usage: AgentUsage?
}

struct AgentUsage: Codable {
    let inputTokens: Int
    let outputTokens: Int
    let totalTokens: Int
}

struct AgentServiceHealth: Decodable {
    let ok: Bool
    let service: String
    let model: String?
    let provider: String?
    let cloudSync: Bool?
    let appleSignIn: Bool?
    let cloudScheduler: Bool?
    let schedulerEnabled: Bool?
}

struct AgentServiceDiagnostics: Decodable {
    let ok: Bool
    let service: String
    let uptimeSeconds: Int
    let startedAt: String?
    let provider: String?
    let model: String?
    let schedulerEnabled: Bool?
    let timeZone: String?
    let localFallback: Bool?
    let appTokenConfigured: Bool?
    let storage: String?
    let logRotation: String?
    let configurationOK: Bool?
}

struct DeviceAccount: Codable, Hashable {
    let id: UUID
    let displayName: String
    let createdForDevice: Bool
    let accountKind: String?

    var isAppleLinked: Bool { accountKind == "apple" }
}

struct DeviceRegistration: Decodable {
    let account: DeviceAccount
    let syncToken: String
}

struct CloudSnapshot: Decodable {
    let account: DeviceAccount
    let cards: [AgentCard]
    let version: Int
    let updatedAt: String
}

struct CloudSyncResponse: Decodable {
    let conflict: Bool
    let account: DeviceAccount
    let cards: [AgentCard]
    let version: Int
    let updatedAt: String
}

struct AppleAccountLinkResponse: Decodable {
    let account: DeviceAccount
}

enum AgentAPIError: LocalizedError {
    case invalidConfiguration
    case invalidResponse
    case network(URLError)
    case server(String)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration:
            "Agent 服务地址配置无效。"
        case .invalidResponse:
            "Agent 服务返回了无法识别的响应。"
        case .network:
            "无法连接 Agent 服务。请确认后端已经启动。"
        case .server(let message):
            message
        case .decoding:
            "Agent 服务返回的数据格式不兼容。"
        }
    }
}

private struct DraftRequest: Encodable {
    let request: String
}

private struct RunRequest: Encodable {
    let card: AgentCard
    let input: String
    let memories: [AgentMemory]
}

private struct DeviceRegistrationRequest: Encodable {
    let deviceId: String
    let deviceName: String
}

private struct CloudUploadRequest: Encodable {
    let cards: [AgentCard]
    let baseVersion: Int
}

private struct EmptyRequest: Encodable {}

private struct AppleAccountLinkRequest: Encodable {
    let identityToken: String
    let nonce: String
    let displayName: String?
}

private struct PushRegistrationRequest: Encodable {
    let deviceToken: String
    let environment: String
}

private struct PushRegistrationResponse: Decodable {
    let ok: Bool
    let registeredDevices: Int
}

private struct APIErrorEnvelope: Decodable {
    let error: APIErrorBody
}

private struct APIErrorBody: Decodable {
    let code: String
    let message: String
}
