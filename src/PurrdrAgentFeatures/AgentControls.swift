import Foundation
import PurrdrCore

/// Agent 控制(#561,延伸 ADR-0013、ADR-0037):模型、effort、權限模式的**目前值、可選項與停用原因**,收在一個純值型別裡。
///
/// 目前值與可選項一律來自主機服務的 `agent.controls`(`ReportedAgentControls`):來源優先序(status line 檔、對話紀錄 metadata、
/// 畫面判讀)只在主機,app 不讀畫面狀態列、不比對 Agent 文字。這裡只合成顯示與停用原因。
/// 主機沒宣告 `agent_controls`(`needsHostUpdate`)時不顯示值,說明「需要更新主機服務」,不退回解析。
/// 標題列、輸入列膠囊、面板都讀同一份,不各自重寫。停用原因(`permissionModeLock`)也只有一套。
/// 不碰主機、不讀時鐘;切換程序(按鍵、驗證)仍在聊天 model,見 #561 第二步。
public struct AgentControls: Sendable, Equatable {
    /// 停用原因的連線與 Agent 狀態輸入。
    public struct Link: Sendable, Equatable {
        public var isReadOnly: Bool
        public var isOffline: Bool
        /// 已經讀到這個聊天的 Agent(方言的「做不到」原因要有 Agent 才算)。
        public var hasAgent: Bool
        /// 有問題在等使用者回答(`/model` 面板這時不會出現)。
        public var hasPrompt: Bool
        public var agentStatus: AgentStatus

        public init(
            isReadOnly: Bool = false, isOffline: Bool = false, hasAgent: Bool = false, hasPrompt: Bool = false,
            agentStatus: AgentStatus = .unknown
        ) {
            self.isReadOnly = isReadOnly
            self.isOffline = isOffline
            self.hasAgent = hasAgent
            self.hasPrompt = hasPrompt
            self.agentStatus = agentStatus
        }
    }

    /// 面板的權限選項為什麼停用(#380);可切換時是 `nil`。
    public enum PermissionModeLock: Equatable, Sendable {
        case readOnlyDevice
        case offline
        /// Agent 在工作:這個 Agent 的切換只驗證過閒置時(Antigravity)。
        case working
        /// Agent 在等使用者回覆:這時 Shift+Tab 會變成「核准」。
        case waitingForYou
        /// 主機服務太舊、不提供控制狀態(沒宣告 `agent_controls`):請使用者更新主機服務。
        case hostServiceOutdated
    }

    /// 模型選擇為什麼停用(#384);可選時是 `nil`。停用時膠囊仍可點開 sheet,sheet 只顯示目前模型與這個原因。
    public enum ModelChoiceLock: Equatable, Sendable {
        case readOnlyDevice
        case offline
        /// Agent 在等使用者回覆:這時 `/model` 面板不會出現。
        case waitingForYou
        /// Agent 在工作:`/model` 會排進佇列。
        case working
        /// 這個 Agent 沒有在 app 內切換模型的功能(Codex 等)。
        case agentLacksFeature
        /// 這個 Agent 的切換方式還沒驗證過,所以不開放。
        case notVerified(documentedFor: String)
        /// 這台主機做不到。
        case hostCannot
        /// 主機服務太舊、不提供控制狀態(沒宣告 `agent_controls`):請使用者更新主機服務。
        case hostServiceOutdated

        public init(_ unavailability: FeatureUnavailability) {
            switch unavailability {
            case .agentLacksFeature: self = .agentLacksFeature
            case .notVerified(let version): self = .notVerified(documentedFor: version)
            case .hostCannot: self = .hostCannot
            }
        }

        /// 對應三種「不能用」的原因;因為唯讀、離線、等你回覆、工作中而停用的不算。
        public var unavailability: FeatureUnavailability? {
            switch self {
            case .agentLacksFeature: .agentLacksFeature
            case .notVerified(let version): .notVerified(documentedFor: version)
            case .hostCannot: .hostCannot
            case .readOnlyDevice, .offline, .waitingForYou, .working, .hostServiceOutdated: nil
            }
        }
    }

    /// 切換權限模式後 app 自己知道「剛切到哪個模式」:主機回報的值還是切換當下那個(對話紀錄尚未寫入、畫面又只能推測)時,
    /// 先顯示切到的模式;主機的值一變就以主機為準。這是 app 對自己動作的記憶,不是解析任何文字。
    public struct SwitchedMode: Sendable, Equatable {
        public var mode: AgentPermissionMode
        /// 切換當下主機回報的權限模式原值。
        public var reportedValue: String?

        public init(mode: AgentPermissionMode, reportedValue: String?) {
            self.mode = mode
            self.reportedValue = reportedValue
        }
    }

    private let dialect: ScreenDialect
    private let reported: ReportedAgentControls?
    private let switched: SwitchedMode?
    private let link: Link
    /// 主機服務沒宣告 `agent_controls`:不顯示任何值,說明需要更新主機服務。
    public let needsHostUpdate: Bool

    public init(
        dialect: ScreenDialect, reported: ReportedAgentControls? = nil, needsHostUpdate: Bool = false,
        switched: SwitchedMode? = nil, link: Link = Link()
    ) {
        self.dialect = dialect
        self.reported = needsHostUpdate ? nil : reported
        self.needsHostUpdate = needsHostUpdate
        self.switched = switched
        self.link = link
    }

    // MARK: - 值

    /// 這個 Agent 的畫面有可讀的狀態列(Antigravity):模式、模型、effort 只顯示、不能在 app 切換。
    public var readsStatusLine: Bool { dialect.statusLine != nil }

    /// 目前模型的顯示名稱;主機還沒回報或讀不出是 `nil`。
    public var modelName: String? {
        guard let model = reported?.model, let value = model.knownValue else { return nil }
        return model.display.flatMap { $0.isEmpty ? nil : $0 } ?? TranscriptMetadata.displayName(ofModel: value)
    }

    /// 目前模型的原值(對模型目錄用)。
    public var modelID: String? { reported?.model.knownValue }

    /// 目前的 effort 原值。
    public var effortLevel: String? { reported?.effort.knownValue }

    /// 目前的 effort 顯示名稱(「中」);還沒讀到是 `nil`。
    public var effortDisplayName: String? { effortLevel.flatMap(Self.effortName(of:)) }

    /// 「Opus 5.5 · 中」;沒有 effort 時只有模型名,還沒讀到是 `nil`。
    public var modelSummary: String? {
        guard let name = modelName else { return nil }
        guard let effort = effortDisplayName else { return name }
        return "\(name) · \(effort)"
    }

    public static func effortName(of level: String) -> String? {
        switch level.lowercased() {
        case "low": String(localized: "Low")
        case "medium": String(localized: "Medium")
        case "high": String(localized: "High")
        case "xhigh": String(localized: "Extra High")
        case "max": String(localized: "Max")
        default: level.isEmpty ? nil : level
        }
    }

    /// 目前的權限模式(主機回報;Agent 沒有、讀不出、不認得的值是 `nil`)。
    public var permissionMode: AgentPermissionMode? {
        let reportedValue = reported?.permissionMode.knownValue
        if let switched, switched.reportedValue == reportedValue { return switched.mode }
        return reportedValue.flatMap { AgentPermissionMode(transcriptValue: $0) }
    }

    /// 主機回報的權限模式原值(切換後記下當下的值用)。
    public var reportedPermissionModeValue: String? { reported?.permissionMode.knownValue }

    /// Codex 的核准政策原文(例:`on-request`);只顯示,不能在手機切換。
    public var approvalPolicy: String? { reported?.approvalPolicy }

    // MARK: - 可選項與能力

    /// 只有畫面方言有權限模式(Claude Code)且驗證過才開放切換。
    public var supportsPermissionMode: Bool { dialect.switchesPermissionMode }

    /// 面板上的模式選項(依輪替順序,主機只列可切換的,app 不再過濾);目前是 `dontAsk` 這類不在輪替裡的模式時多一列只顯示的它。
    public var permissionModeOptions: [AgentPermissionMode] {
        var options = (reported?.permissionModeOptions ?? []).compactMap { AgentPermissionMode(transcriptValue: $0) }
        if let permissionMode, !options.isEmpty, !options.contains(permissionMode) { options.append(permissionMode) }
        return options
    }

    /// 模型膠囊要顯示:Claude(可切換),或 Codex 有讀到目前模型(只顯示、說明不能在 app 內切換,#384)。
    public var showsModelCapsule: Bool { supportsPermissionMode || (dialect.showsModelName && modelName != nil) }

    // MARK: - 停用原因

    public var permissionModeLock: PermissionModeLock? {
        if needsHostUpdate { return .hostServiceOutdated }
        if link.isReadOnly { return .readOnlyDevice }
        if link.isOffline { return .offline }
        if link.agentStatus == .blocked { return .waitingForYou }
        if link.agentStatus == .working, dialect.switchesPermissionModeOnlyWhenIdle { return .working }
        return nil
    }

    public var modelChoiceLock: ModelChoiceLock? {
        if link.hasAgent, let reason = dialect.modelChoiceUnavailability { return ModelChoiceLock(reason) }
        if needsHostUpdate { return .hostServiceOutdated }
        if link.isReadOnly { return .readOnlyDevice }
        if link.isOffline { return .offline }
        if link.agentStatus == .blocked || link.hasPrompt { return .waitingForYou }
        if link.agentStatus == .working { return .working }
        return nil
    }

    /// 能開模型選擇所需的聊天狀態(#561):`Link` 之外、只有聊天才知道的輸入。
    public struct ChooseModelInputs: Sendable, Equatable {
        public var hasTarget: Bool
        public var isSending: Bool
        public var hasPanel: Bool
        public var isChoosingModel: Bool

        public init(
            hasTarget: Bool = true, isSending: Bool = false, hasPanel: Bool = false,
            isChoosingModel: Bool = false
        ) {
            self.hasTarget = hasTarget
            self.isSending = isSending
            self.hasPanel = hasPanel
            self.isChoosingModel = isChoosingModel
        }
    }

    /// 能開模型選擇:只有 Claude(`/model` 面板一步選定)、閒置、沒有問題在等、沒有別的面板、
    /// 非唯讀與離線。工作中時 `/model` 會排進佇列,所以不開放。
    public func canChooseModel(_ chat: ChooseModelInputs) -> Bool {
        dialect.canChooseModel && chat.hasTarget && !link.isReadOnly && !link.isOffline && !chat.isSending
            && !link.hasPrompt && !chat.hasPanel && link.agentStatus != .working
            && link.agentStatus != .blocked && !chat.isChoosingModel
    }

    /// 膠囊可以操作:讀到目前模式、沒在切換、沒有停用原因。
    public func canSwitchPermissionMode(isSwitching: Bool) -> Bool {
        supportsPermissionMode && permissionMode != nil && !isSwitching && permissionModeLock == nil
    }
}

/// 切換權限模式失敗的原因(#306)。
public enum PermissionModeFailure: Error, Equatable, Sendable {
    /// 試了 `attempts` 次，畫面上沒有看到 `target`。
    case notReached(attempts: Int, target: AgentPermissionMode)
    /// 輪替一圈沒有出現目標模式(略過權限、自動):這個 session 沒有開。
    case modeUnavailable(AgentPermissionMode)
    /// 讀不到畫面，不知道目前是哪個模式。
    case unreadable(target: AgentPermissionMode)
    /// 按鍵沒送到主機。
    case keysFailed(target: AgentPermissionMode)
    /// 對話已被換成別的(送出前比對不符)，什麼都沒按。
    case paneChanged(target: AgentPermissionMode)

    /// 再試一次要切到的模式;略過權限沒開時再試沒有意義。
    public var target: AgentPermissionMode? {
        switch self {
        case .notReached(_, let target), .unreadable(let target), .keysFailed(let target), .paneChanged(let target): target
        case .modeUnavailable: nil
        }
    }
}
