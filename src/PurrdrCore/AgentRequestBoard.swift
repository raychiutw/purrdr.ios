import Foundation

/// 主機推來的 Agent 請求變化(`agent_requests.subscribe` 的結果與推送)。
public enum AgentRequestUpdate: Sendable, Equatable {
    /// 訂閱當下還在等的請求。
    case snapshot([HostServiceProtocol.AgentRequest])
    case opened(HostServiceProtocol.AgentRequest)
    case closed(id: String, outcome: HostServiceProtocol.AgentRequestOutcome)
}

/// 權限請求的回答選擇。
public enum PermissionChoice: Sendable, Equatable {
    case allowOnce
    case deny
    /// Claude 提供的選項(`PermissionOption.index`)。
    case option(Int)
}

/// 回答請求時主機已不在等。
public enum AgentRequestError: Error, Equatable, Sendable {
    case gone
}

/// 能收 Agent 請求、回答權限的主機服務連線。
public protocol AgentRequestHosting: Sendable {
    /// `welcome.features`;舊版主機沒有就是空。
    func hostFeatures() async throws -> [String]
    func isReadOnlyDevice() async throws -> Bool
    func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error>
    func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws
}

/// 請求結束後卡片的結果。
public enum AgentRequestResolution: Sendable, Equatable {
    case answered
    case answeredOnTerminal
    case timedOut
    case gone
    case unconfirmed

    /// 結束後要退回看畫面、送按鍵處理。
    public var fallsBackToScreen: Bool { false }
}

/// 一張請求卡:請求本身與結束後的結果(還在等是 `nil`)。
public struct AgentRequestCard: Sendable, Equatable, Identifiable {
    public var request: HostServiceProtocol.AgentRequest
    public var resolution: AgentRequestResolution?
    public var id: String { request.agentRequestId }
    public var isAwaiting: Bool { resolution == nil }
}

/// 這支裝置能不能回答。
public enum AgentRequestAvailability: Sendable, Equatable {
    case canAnswer
    case offline
    case readOnly
    /// 主機服務沒宣告 `agent_requests`:不顯示卡片。
    case unsupported

    public static func resolve(features: [String]?, isReadOnly: Bool, isOnline: Bool) -> AgentRequestAvailability { .canAnswer }
}

/// 一台主機目前的請求卡(純狀態)。
public struct AgentRequestBoard: Sendable, Equatable {
    public private(set) var cards: [AgentRequestCard] = []

    public init() {}

    public mutating func apply(_ update: AgentRequestUpdate) {}

    public mutating func markAnswered(_ id: String) {}

    public mutating func dismiss(_ id: String) {}

    public func card(forPane paneID: String) -> AgentRequestCard? { nil }

    public func suppressesScreenPrompt(paneID: String) -> Bool { false }
}
