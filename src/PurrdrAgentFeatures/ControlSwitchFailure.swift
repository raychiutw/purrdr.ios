import Foundation
import PurrdrCore

/// 切換模型、effort、權限模式沒成功的原因(#1407、ADR-0037)。
///
/// 原因一律來自主機回報的結果(`agent.controls.switch.result` 的 outcome 與 reason)或請求本身的失敗;
/// app 不送按鍵、不讀畫面,所以不再自己判斷「按了幾次沒到」。每個 reason 在畫面各有一句白話說明(`PermissionModeSection`、`ModelCapsule`)。
public struct ControlSwitchFailure: Error, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// 主機:Agent 工作中,現在不能切(`busy` / `working`)。
        case working
        /// 主機:Agent 在等你回覆,先回答再切(`busy` / `waiting_for_answer`)。
        case waitingForAnswer
        /// 主機:這個 Agent 沒有這項控制或沒有切換方式(`unsupported` / `agent_unsupported`)。
        case agentUnsupported
        /// 主機:目標不在可選項,或面板上找不到那個模型、那一級(`unsupported` / `value_not_offered`,也是沒有原因的 `unsupported`)。
        case valueNotOffered
        /// 主機:按了鍵但讀不到畫面確認(`not_applied` / `screen_unreadable`)。
        case screenUnreadable
        /// 主機:面板沒有出現(`not_applied` / `panel_not_found`)。
        case panelNotFound
        /// 主機:按了鍵但畫面確認的是別的值(`not_applied` / `not_reached`)。
        case notReached
        /// 主機:權限模式輪替一圈沒有目標,這段對話沒開那個模式(`not_applied` / `mode_not_in_cycle`)。
        case modeNotInCycle
        /// 主機:電腦上的輸入框有草稿,沒有送出(`not_applied` / `input_not_empty`)。
        case inputNotEmpty
        /// 主機:只能存成之後都用的預設值,為了不改到使用者的設定沒有確認(`not_applied` / `confirm_not_session_only`)。
        case confirmNotSessionOnly
        /// 主機:對話來源拒絕了,設定沒有改(`not_applied` / `refused`)。
        case refused
        /// 主機:送到對話來源但沒有結果,可能已經改了(`not_applied` / `unconfirmed`),不提供重送。
        case unconfirmed
        /// 主機:沒有確認到生效(`not_applied`,沒有原因或 app 不認得的原因)。
        case notApplied
        /// 對話已被換成別的(送出前比對不符),什麼都沒送。
        case paneChanged
        /// 這支裝置是唯讀。
        case readOnlyDevice
        /// 主機服務沒宣告 `agent_controls_switch`:請更新主機服務,不退回送鍵。
        case hostServiceOutdated
        /// 請求沒送到或主機沒回應(連線問題)。
        case requestFailed
    }

    public var control: AgentControlKind
    /// 要切到的目標值(模型名稱、effort 層級、權限模式原值)。
    public var target: String
    public var kind: Kind

    public init(control: AgentControlKind, target: String, kind: Kind) {
        self.control = control
        self.target = target
        self.kind = kind
    }

    /// 這次切換的目標權限模式(只有權限模式的失敗有)。
    public var permissionModeTarget: AgentPermissionMode? {
        control == .permissionMode ? AgentPermissionMode(transcriptValue: target) : nil
    }

    /// 診斷記錄用的類別與錯誤碼(只有控制種類與原因,不含目標值)。
    public var errorDescriptor: ErrorDescriptor {
        ErrorDescriptor(category: "ControlSwitch", code: "\(control.rawValue).\(String(describing: kind))")
    }

    /// 再試一次有沒有意義:目標本來就切不過去、Agent 不支援、主機太舊、唯讀時不提供。
    public var canRetry: Bool {
        switch kind {
        case .working, .waitingForAnswer, .screenUnreadable, .panelNotFound, .notReached, .notApplied, .requestFailed, .paneChanged, .inputNotEmpty, .refused: true
        case .unconfirmed, .agentUnsupported, .valueNotOffered, .modeNotInCycle, .confirmNotSessionOnly, .readOnlyDevice, .hostServiceOutdated: false
        }
    }

    /// 主機回報的結果對到失敗;`switched` 與 `nextTurn`(下一輪生效)沒有失敗。
    public init?(result: AgentControlSwitchResult) {
        guard result.outcome != .switched, result.outcome != .nextTurn else { return nil }
        self.init(control: result.control, target: result.requested, kind: Self.kind(of: result))
    }

    private static func kind(of result: AgentControlSwitchResult) -> Kind {
        switch (result.outcome, result.reason) {
        case (_, .working?): .working
        case (_, .waitingForAnswer?): .waitingForAnswer
        case (_, .agentUnsupported?): .agentUnsupported
        case (_, .valueNotOffered?): .valueNotOffered
        case (_, .screenUnreadable?): .screenUnreadable
        case (_, .panelNotFound?): .panelNotFound
        case (_, .notReached?): .notReached
        case (_, .modeNotInCycle?): .modeNotInCycle
        case (_, .inputNotEmpty?): .inputNotEmpty
        case (_, .confirmNotSessionOnly?): .confirmNotSessionOnly
        case (_, .refused?): .refused
        case (_, .unconfirmed?): .unconfirmed
        // 沒有原因(或不認得的原因)照 outcome 處理。
        case (.busy, nil): .working
        case (.unsupported, nil): .valueNotOffered
        case (.notApplied, nil), (.switched, nil), (.nextTurn, nil): .notApplied
        }
    }
}
