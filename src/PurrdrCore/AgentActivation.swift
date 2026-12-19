import Foundation

/// 啟用 Agent(purrdr.host#378、ADR-0033、GLOSSARY「啟用 Agent」):主機記錄哪些裝置啟用了哪種 Agent,
/// 第一支啟用時把該 Agent 需要的設定全部裝好,最後一支停用才全部還原。`welcome.features` 要有 `agent_activation`。
public protocol AgentActivationManaging: Sendable {
    /// `agent_activation.status`(唯讀):各 Agent 的啟用狀態。
    func agentActivations() async throws -> [AgentActivation]
    /// `agent_activation.enable`(寫入類):這支裝置啟用;已啟用但某項沒裝好時再送一次就是「再試一次」。回覆是所有 Agent 的最新狀態。
    func enableAgent(_ agent: AgentID) async throws -> [AgentActivation]
    /// `agent_activation.disable`(寫入類):這支裝置停用。
    func disableAgent(_ agent: AgentID) async throws -> [AgentActivation]
}

/// 一種 Agent 在這台主機上的啟用狀態。
public struct AgentActivation: Sendable, Equatable {
    /// 啟用這種 Agent 時主機要裝的一項設定。不認得的項目在轉換時就丟掉(協定之後可能增加)。
    public struct Item: Sendable, Equatable {
        public enum Kind: String, Sendable, Equatable {
            /// herdr 的 Agent 整合。
            case agentIntegration = "agent_integration"
            /// Claude Code hook。
            case claudeHook = "claude_hook"
        }

        public enum State: Sendable, Equatable {
            case installed, notInstalled, installing
            /// 這次安裝失敗(附原因碼)。
            case failed
            /// 被使用者或組織的設定鎖住(例如 Claude Code 的 `disableAllHooks`)。
            case locked
            case notApplicable
            /// 不認得的狀態(較新的主機服務才有):不當成失敗。
            case unrecognized
        }

        public var kind: Kind
        public var state: State
        /// 失敗或鎖住的原因碼(例如 `agent_integration_agent_not_found`、`settings_locked`)。
        public var reason: String?
        /// 原因的安全摘要(英文)。
        public var message: String?

        public init(kind: Kind, state: State, reason: String? = nil, message: String? = nil) {
            self.kind = kind
            self.state = state
            self.reason = reason
            self.message = message
        }
    }

    public var agent: AgentID
    /// 這支裝置是否啟用。
    public var isEnabled: Bool
    /// 目前有幾支已配對、未撤銷的裝置啟用(含這支)。
    public var deviceCount: Int
    public var items: [Item]
    /// 這次操作新裝好了設定,已經在跑的這種 Agent 要重開才生效(只有 enable 的回覆可能為真)。
    public var restartRequired: Bool

    public init(agent: AgentID, isEnabled: Bool, deviceCount: Int, items: [Item], restartRequired: Bool = false) {
        self.agent = agent
        self.isEnabled = isEnabled
        self.deviceCount = deviceCount
        self.items = items
        self.restartRequired = restartRequired
    }

    /// 另外還有幾支裝置也在用(不含這支);沒啟用時是全部。
    public var otherDeviceCount: Int { max(0, deviceCount - (isEnabled ? 1 : 0)) }
}
