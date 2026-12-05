import Foundation

/// 一個 Agent 的 herdr 整合狀態(`agent_integration.status`,#828、raychiutw/purrdr.host#169)。
///
/// 沒有裝整合時 herdr 不會回報 Agent 的 session,聊天讀不到對話。
public struct AgentIntegrationEntry: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case current
        /// 已安裝但比這版 herdr 帶的舊(重裝即更新)。
        case outdated
        case notInstalled
        /// 這版 herdr 沒有這個 Agent 的整合。
        case unsupported
        /// 主機回了不認得的值(較新的主機服務)。
        case unknown
    }

    public var agent: AgentID
    public var state: State
    /// 安裝紀錄顯示是 Purrdr 裝的:只有這種才能還原。
    public var installedByPurrdr: Bool

    public init(agent: AgentID, state: State, installedByPurrdr: Bool = false) {
        self.agent = agent
        self.state = state
        self.installedByPurrdr = installedByPurrdr
    }

    /// 要請使用者安裝(沒裝或太舊)。
    public var needsInstall: Bool { state == .notInstalled || state == .outdated }
}

/// 安裝成功的結果。
public struct AgentIntegrationInstallOutcome: Sendable, Equatable {
    public var entry: AgentIntegrationEntry
    /// 已經在跑的 Agent 不會補送 session,要重開才生效(主機永遠回 true)。
    public var restartRequired: Bool

    public init(entry: AgentIntegrationEntry, restartRequired: Bool) {
        self.entry = entry
        self.restartRequired = restartRequired
    }
}

/// 安裝或還原失敗的原因(主機的 `agent_integration_*` 錯誤碼)。
public enum AgentIntegrationError: Error, Equatable, Sendable {
    case herdrNotFound
    /// herdr 太舊,沒有 integration 指令。
    case herdrTooOld
    /// 該 Agent 的設定資料夾不存在:先裝 Agent。
    case agentNotFound
    /// herdr 沒有這個 Agent 的整合(或 Purrdr 不代裝這種 Agent)。
    case unsupported
    case permissionDenied
    /// 其他失敗;`detail` 是主機整理過的輸出摘要。
    case failed(String)
}

/// Purrdr 代裝整合的 Agent(主機服務只接受這六種)。
public enum AgentIntegrationCatalog {
    public static let installable: [AgentID] = [.claude, .codex, .grok, .agy, .pi, .omp]

    public static func isInstallable(_ agent: AgentID) -> Bool { installable.contains(agent) }

    /// 安裝會動到的檔案(照 purrdr.host 對 herdr 0.9.5 的實測;路徑在家目錄底下,Windows 也是)。同意畫面照實列出。
    public struct TouchedFile: Sendable, Equatable {
        public var path: String
        /// 新增的檔案;否則是在既有檔案加一筆(使用者原有的內容原樣保留)。
        public var isNew: Bool
    }

    public static func touchedFiles(for agent: AgentID) -> [TouchedFile] {
        func new(_ path: String) -> TouchedFile { TouchedFile(path: path, isNew: true) }
        func edit(_ path: String) -> TouchedFile { TouchedFile(path: path, isNew: false) }
        return switch agent {
        case .claude: [new("~/.claude/hooks/herdr-agent-state.sh"), edit("~/.claude/settings.json")]
        case .codex: [new("~/.codex/herdr-agent-state.sh"), new("~/.codex/hooks.json"), edit("~/.codex/config.toml")]
        case .grok: [new("~/.grok/hooks/herdr-agent-state.sh"), new("~/.grok/hooks/herdr.json")]
        case .agy: [new("~/.gemini/config/hooks/herdr-agent-state.sh"), new("~/.gemini/config/hooks.json")]
        case .pi: [new("~/.pi/agent/extensions/herdr-agent-state.ts")]
        case .omp: [new("~/.omp/agent/extensions/herdr-omp-agent-state.ts")]
        default: []
        }
    }

    /// 可直接拷貝到主機上執行的手動指令(安裝失敗時的退路)。
    public static func manualCommand(for agent: AgentID) -> String {
        "herdr integration install \(agent.canonicalName)"
    }
}

/// Agent 整合的主機端:一律經主機服務(SSH 橋接與 HTTPS 共用)。主機服務沒有或太舊時照實回報,不退回 SSH。
public protocol AgentIntegrationProviding: Sendable {
    func status() async throws -> [AgentIntegrationEntry]
    func install(_ agent: AgentID) async throws -> AgentIntegrationInstallOutcome
    /// 還原 Purrdr 裝的整合;沒動任何檔案(不是 Purrdr 裝的)時回 `false`。
    func restore(_ agent: AgentID) async throws -> Bool
}
