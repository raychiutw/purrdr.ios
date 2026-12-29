import Foundation
import PurrdrCore

/// Agent 控制(#561,延伸 ADR-0013、ADR-0037):模型、effort、權限模式的**目前值、可選項與停用原因**,收在一個純值型別裡。
///
/// 目前值與可選項一律來自主機服務的 `agent.controls`(`ReportedAgentControls`):來源優先序(status line 檔、對話紀錄 metadata、
/// 畫面判讀)只在主機,app 不讀畫面狀態列、不比對 Agent 文字。這裡只合成顯示與停用原因。
/// 主機沒宣告 `agent_controls`(`needsHostUpdate`)時不顯示值,說明「需要更新主機服務」,不退回解析。
/// 標題列、輸入列膠囊、面板都讀同一份,不各自重寫。停用原因(`permissionModeLock`)也只有一套。
/// 不碰主機、不讀時鐘。切換由主機執行(`agent.controls.switch`,#1407):app 不送按鍵、不讀畫面驗證,
/// 這裡只決定「現在能不能切」(唯讀、離線、等你回覆、主機服務沒宣告切換能力);忙碌、不支援等原因以主機回報的結果為準
/// (`ControlSwitchFailure`)。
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

    /// 控制項(權限模式、模型、Ultracode)為什麼停用;可切換時是 `nil`。**三個控制項共用這一份**:
    /// 共同的條件(主機太舊、唯讀、離線、等你回覆、工作中)只在 `commonLock(...)` 判斷一次,各控制項只加自己特有的原因
    /// (`agentLacksFeature` 只有模型、`unreadable` 只有 Ultracode)。說明文字也只在 `ControlLockText`(Features)寫一份。
    public enum ControlLock: Equatable, Sendable {
        case readOnlyDevice
        case offline
        /// Agent 在等使用者回覆:Shift+Tab 會變「核准」、`/model` 面板不會出現、`/effort` 也不能切。
        case waitingForYou
        /// Agent 在工作,而主機沒宣告 `agent_controls_switch_working`(權限模式不預先停用,由主機回 busy)。
        case working
        /// 主機服務太舊、不提供控制狀態或不會切換(沒宣告 `agent_controls`、`agent_controls_switch`):請使用者更新主機服務。
        case hostServiceOutdated
        /// (只有模型)這個 Agent 沒有在 app 內切換模型的功能(Codex 等)。
        case agentLacksFeature
        /// (只有 Ultracode)主機讀不出目前是開或關,所以不讓切換。
        case unreadable
    }

    // 以下三個是語意別名(讓各控制項的呼叫端讀起來清楚),不是過渡用的相容層。
    public typealias PermissionModeLock = ControlLock
    public typealias ModelChoiceLock = ControlLock
    public typealias UltracodeLock = ControlLock

    /// Ultracode 開關的狀態(`nil` 是不顯示):主機讀到是 `on`／`off`,讀不出來是 `unknown`(顯示但停用並說明)。
    public enum UltracodeState: Equatable, Sendable {
        case on
        case off
        case unknown
    }

    private let reported: ReportedAgentControls?
    private let link: Link
    /// 主機宣告 `agent_controls_switch_working`:模型、effort、Ultracode 在 Agent 工作中也能切(#1577)。
    private let switchesWhileWorking: Bool
    /// 主機服務沒宣告 `agent_controls`:不顯示任何值,說明需要更新主機服務。
    public let needsHostUpdate: Bool
    /// 主機服務沒宣告 `agent_controls_switch`:看得到值,但切換停用並說明需要更新主機服務。
    public let switchNeedsHostUpdate: Bool
    /// 主機回過 `unsupported`/`agent_unsupported`:這個 Agent 沒有在 app 內切換模型的功能。
    public let modelSwitchUnsupported: Bool
    /// 主機明確沒宣告 `agent_controls_ultracode`:不顯示 Ultracode(`nil`〔還不知道〕不算)。
    public let ultracodeUnadvertised: Bool

    public init(
        reported: ReportedAgentControls? = nil, needsHostUpdate: Bool = false, switchNeedsHostUpdate: Bool = false,
        modelSwitchUnsupported: Bool = false, ultracodeUnadvertised: Bool = false, switchesWhileWorking: Bool = false, link: Link = Link()
    ) {
        self.ultracodeUnadvertised = ultracodeUnadvertised
        self.switchesWhileWorking = switchesWhileWorking
        self.reported = needsHostUpdate ? nil : reported
        self.needsHostUpdate = needsHostUpdate
        self.switchNeedsHostUpdate = switchNeedsHostUpdate
        self.modelSwitchUnsupported = modelSwitchUnsupported
        self.link = link
    }

    // MARK: - 值

    /// 目前模型的顯示名稱;主機還沒回報或讀不出是 `nil`。
    public var modelName: String? {
        guard let model = reported?.model, let value = model.knownValue else { return nil }
        return model.display.flatMap { $0.isEmpty ? nil : $0 } ?? value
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
        knownEffortName(of: level) ?? (level.isEmpty ? nil : level)
    }

    /// app 認得的推理強度名稱;不認得的是 `nil`。
    public static func knownEffortName(of level: String) -> String? {
        switch level.lowercased() {
        case "low": String(localized: "Low")
        case "medium": String(localized: "Medium")
        case "high": String(localized: "High")
        case "xhigh": String(localized: "Extra High")
        case "max": String(localized: "Max")
        default: nil
        }
    }

    /// 目前的權限模式(主機回報;Agent 沒有、讀不出、不認得的值是 `nil`)。
    public var permissionMode: AgentPermissionMode? {
        reported?.permissionMode.knownValue.flatMap { AgentPermissionMode(transcriptValue: $0) }
    }

    /// Codex 的核准政策原文(例:`on-request`);只顯示,不能在手機切換。
    public var approvalPolicy: String? { reported?.approvalPolicy }

    // MARK: - 可選項與能力

    /// 這個 Agent 有權限模式:以主機回報為準(`unsupported` 就沒有),不看 app 端的 Agent 方言。
    /// 主機服務太舊時也顯示(控制項說明「需要更新主機服務」)。
    public var supportsPermissionMode: Bool {
        needsHostUpdate || (reported.map { $0.permissionMode.state != .unsupported } ?? false)
    }

    /// 目前模型可選的 effort 層級(主機依模型目錄給);還沒讀到是空的。
    public var effortOptions: [String] { reported?.effortOptions ?? [] }

    /// 主機給的 effort 層級只是預設的五級、不是依模型目錄確定的(`effort_options_source == default`)。
    public var effortOptionsAreDefault: Bool { reported?.effortOptionsSource == "default" }

    /// 面板上的模式選項(依輪替順序,主機只列可切換的,app 不再過濾);目前是 `dontAsk` 這類不在輪替裡的模式時多一列只顯示的它。
    public var permissionModeOptions: [AgentPermissionMode] {
        var options = (reported?.permissionModeOptions ?? []).compactMap { AgentPermissionMode(transcriptValue: $0) }
        if let permissionMode, !options.isEmpty, !options.contains(permissionMode) { options.append(permissionMode) }
        return options
    }

    /// 模型膠囊要顯示:這個 Agent 有權限模式(Claude 這類可控制的),或主機讀到目前模型(Codex 只顯示、說明不能在 app 內切換,#384),
    /// 或主機服務太舊要提示更新。全以主機回報為準。
    public var showsModelCapsule: Bool { supportsPermissionMode || modelName != nil }

    // MARK: - Ultracode(purrdr.ios#1448)

    /// Ultracode 開關:主機回報 `unsupported`、沒回這欄(舊版主機服務)或沒宣告能力都是 `nil`(不顯示、不提示);
    /// `unknown` 是顯示但停用;`known` 依值。看不懂的值當 `unknown`(不猜)。
    public var ultracode: UltracodeState? {
        guard !ultracodeUnadvertised, let control = reported?.ultracode else { return nil }
        switch control.state {
        case .unsupported: return nil
        case .unknown: return .unknown
        case .known:
            switch control.value {
            case "on": return .on
            case "off": return .off
            default: return .unknown
            }
        }
    }

    // MARK: - 停用原因

    /// 共同的停用條件,依序:主機太舊 > (`beforeLink`:控制項自己的原因) > 唯讀 > 離線 > 等你回覆 > 工作中(`blocksWhileWorking`)。
    private func commonLock(blocksWhileWorking: Bool, beforeLink: ControlLock? = nil) -> ControlLock? {
        if needsHostUpdate || switchNeedsHostUpdate { return .hostServiceOutdated }
        if let beforeLink { return beforeLink }
        if link.isReadOnly { return .readOnlyDevice }
        if link.isOffline { return .offline }
        if link.agentStatus == .blocked || link.hasPrompt { return .waitingForYou }
        if blocksWhileWorking, !switchesWhileWorking, link.agentStatus == .working { return .working }
        return nil
    }

    /// 權限模式:工作中不預先停用(能不能切由主機回報的結果為準)。
    public var permissionModeLock: PermissionModeLock? { commonLock(blocksWhileWorking: false) }

    /// 模型選擇:另有「這個 Agent 不能切」(排在唯讀之前)。
    public var modelChoiceLock: ModelChoiceLock? {
        commonLock(blocksWhileWorking: true, beforeLink: modelSwitchUnsupported ? .agentLacksFeature : nil)
    }

    /// Ultracode:沒有這個控制項(不顯示)就沒有停用原因;主機讀不出目前狀態另有 `unreadable`。
    public var ultracodeLock: UltracodeLock? {
        guard let state = ultracode else { return nil }
        return commonLock(blocksWhileWorking: true) ?? (state == .unknown ? .unreadable : nil)
    }

    /// 能開模型選擇:沒有停用原因(主機回報為準,見 `modelChoiceLock`)且聊天沒有別的狀態擋著(送出中)。
    public func canChooseModel(isSending: Bool, hasTarget: Bool = true) -> Bool {
        hasTarget && !isSending && modelChoiceLock == nil
    }

    /// 膠囊可以操作:讀到目前模式、沒在切換、沒有停用原因。
    public func canSwitchPermissionMode(isSwitching: Bool) -> Bool {
        supportsPermissionMode && permissionMode != nil && !isSwitching && permissionModeLock == nil
    }
}
