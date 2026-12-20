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
    /// `agent_activation.register`(寫入類,purrdr.host#381):升級後第一次連上新版主機服務,一次交出這支裝置本機啟用的 Agent 清單,
    /// 語意等同逐一啟用,冪等。
    func registerAgents(_ agents: [AgentID]) async throws -> [AgentActivation]
}

/// 一種 Agent 在這台主機上的啟用狀態。
public struct AgentActivation: Sendable, Equatable {
    /// 啟用這種 Agent 時主機要裝的一項設定。不認得的項目(協定之後可能增加)留成 `.unknown`,畫面照樣依 state 顯示,並記診斷。
    public struct Item: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            /// herdr 的 Agent 整合。
            case agentIntegration
            /// Claude Code hook。
            case claudeHook
            /// Codex 標題帶 thread ID(ADR-0028)。
            case codexPaneTitle
            /// Antigravity 手機核准 hook。
            case antigravityApproval
            /// Antigravity 用量讀取。
            case antigravityUsage
            /// 不認得的項目(較新的主機服務才有)。
            case unknown

            public init(name: String) {
                self = switch name {
                case "agent_integration": .agentIntegration
                case "claude_hook": .claudeHook
                case "codex_pane_title": .codexPaneTitle
                case "antigravity_approval": .antigravityApproval
                case "antigravity_usage": .antigravityUsage
                default: .unknown
                }
            }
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
        /// 失敗或鎖住的原因碼(例如 `agent_integration_agent_not_found`、`claude_settings_locked`)。只用來挑白話說明,不用來判斷分類。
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

extension AgentActivation {
    /// 這一種 Agent 有項目失敗或被鎖住。
    public func hasItem(_ state: Item.State) -> Bool { items.contains { $0.state == state } }

    /// 第一個失敗(或鎖住)的項目種類,給畫面挑說明用。
    public func firstItem(_ state: Item.State) -> Item? { items.first { $0.state == state } }
}

/// 失敗或鎖住的原因碼對應的白話說明種類(purrdr.host#393)。畫面顯示與能不能再試**只看每項的 state**:
/// locked 是使用者自己的設定擋住(重試沒用,說明要怎麼處理),failed 可以再試一次;原因碼只用來挑說明。
/// 認不得的原因碼是 `unrecognized`(通用說明並記診斷)。
public enum AgentActivationReason: Sendable, Equatable {
    case claudeSettingsLocked
    case claudeSettingsUnreadable
    case codexConfigUnreadable
    case codexConfigReadOnly
    case antigravityApprovalUnreadable
    case antigravityApprovalReadOnly
    case antigravityUsageUnreadable
    case antigravityUsageReadOnly
    /// 認得的 failed 原因碼(找不到、權限、寫入錯誤、內部錯誤):共用一句加「再試一次」。
    case failed
    case unrecognized

    private static let lockedCodes: [String: AgentActivationReason] = [
        "claude_settings_locked": .claudeSettingsLocked,
        "claude_settings_not_json": .claudeSettingsUnreadable,
        "codex_pane_title_config_unsafe": .codexConfigUnreadable,
        "codex_pane_title_settings_locked": .codexConfigReadOnly,
        "antigravity_approval_settings_not_json": .antigravityApprovalUnreadable,
        "antigravity_approval_settings_locked": .antigravityApprovalReadOnly,
        "antigravity_usage_settings_not_json": .antigravityUsageUnreadable,
        "antigravity_usage_settings_locked": .antigravityUsageReadOnly,
    ]

    private static let failedCodes: Set<String> = [
        "agent_integration_herdr_not_found", "agent_integration_herdr_too_old", "agent_integration_agent_not_found",
        "agent_integration_unsupported", "agent_integration_permission_denied", "agent_integration_failed",
        "agent_integration_internal_error", "agent_integration_journal_failed",
        "claude_not_found", "claude_write_failed", "claude_internal_error",
        "codex_pane_title_config_not_found", "codex_pane_title_permission_denied", "codex_pane_title_failed",
        "codex_pane_title_journal_failed", "codex_pane_title_internal_error",
        "antigravity_approval_not_found", "antigravity_approval_write_failed", "antigravity_approval_internal_error",
        "antigravity_usage_not_found", "antigravity_usage_write_failed", "antigravity_usage_internal_error",
    ]

    public init(code: String?, state: AgentActivation.Item.State) {
        guard let code else {
            self = .unrecognized
            return
        }
        switch state {
        case .locked: self = Self.lockedCodes[code] ?? .unrecognized
        case .failed: self = Self.failedCodes.contains(code) ? .failed : .unrecognized
        default: self = .unrecognized
        }
    }
}

extension UnknownInterpretation {
    /// 啟用狀態裡含有「認不得」的部分:不認得的項目種類、不認得的狀態、failed／locked 附了認不得的原因碼。只記類別,不記內容。
    public static func kinds(in activations: [AgentActivation]) -> Set<InterpretationKind> {
        for activation in activations {
            for item in activation.items {
                if item.kind == .unknown || item.state == .unrecognized { return [.agentActivation] }
                if (item.state == .failed || item.state == .locked), AgentActivationReason(code: item.reason, state: item.state) == .unrecognized {
                    return [.agentActivation]
                }
            }
        }
        return []
    }
}
