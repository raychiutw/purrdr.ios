import Foundation
import Observation
import PurrdrCore

/// 切換程序要用到聊天 model 的哪些東西(#1407):呼叫主機、把結果內嵌的控制狀態更新到畫面、提示與觸覺。
/// 切換的順序與驗證都在主機(`agent.controls.switch`);這裡沒有送按鍵、讀畫面、面板。
@MainActor
package protocol AgentControlSwitchingHost: AnyObject {
    /// 目前的控制(值、可選項、停用原因);每次呼叫都是最新的答案。
    var controls: AgentControls { get }
    var isReadOnly: Bool { get }
    /// 請主機切換一項控制(帶 `expected_session`,對話已換掉主機會擋)。
    func switchControl(_ control: AgentControlKind, to value: String) async throws -> AgentControlSwitchResult
    /// 主機回報切換後的控制狀態:直接更新顯示(`switched` 一律已由主機確認)。
    func applySwitched(controls: ReportedAgentControls)
    /// 主機說這個 Agent 沒有在 app 內切換模型的功能。
    func noteModelSwitchUnsupported()
    /// 請求回報主機服務沒宣告 `agent_controls_switch`。
    func noteSwitchNeedsHostUpdate()
    /// 「下一輪生效」的提示要記下回覆當下的 session 與 Agent 狀態。
    var controlSessionKey: String? { get }
    var agentStatus: AgentStatus? { get }
    func setNotice(_ notice: SendNotice?)
    func play(_ feedback: HapticFeedback)
}

/// Agent 控制的切換程序(#1407,延伸 ADR-0013、ADR-0037):模型、effort、權限模式一律請主機切換並依回報結果顯示。
/// 值與停用原因在 `AgentControls`;這裡只持有「切換中」與「最近一次失敗」。同時只做一件切換。
@MainActor
@Observable
package final class AgentControlSwitcher {
    @ObservationIgnored package weak var host: (any AgentControlSwitchingHost)?

    package init() {}

    package struct Active: Equatable, Sendable {
        package var control: AgentControlKind
        package var target: String
    }

    /// 進行中的切換(膠囊顯示轉圈)。
    package private(set) var active: Active?
    /// 最近一次切換失敗的原因(#306);切換成功、再試或換 Agent 時清掉。
    package private(set) var failure: ControlSwitchFailure?

    /// 主機回「下一輪開始生效」、還沒回報新值的切換(只在其他對話來源)。
    ///
    /// 結束條件:主機回報新值、那一項變成讀不出或沒有、換 session、能力消失、同一項又切換,
    /// 或下一輪跑完主機仍回舊值。
    package struct PendingNextTurn: Equatable, Sendable {
        package var target: String
        /// 回覆當下的實際值。
        var previous: String?
        var session: String?
        var turn: Turn

        /// 離「下一輪跑完」還有多遠。回覆時 Agent 正在工作:那一輪不算,要等它結束、下一輪開始再結束。
        enum Turn: Equatable, Sendable {
            case current
            case waiting
            case running
        }

        /// 依 Agent 狀態推進;下一輪跑完回傳 `true`。讀不出狀態不推進。
        mutating func turnEnded(at status: AgentStatus?) -> Bool {
            guard let status, status != .unknown else { return false }
            let isBusy = status == .working || status == .blocked
            switch turn {
            case .current where !isBusy: turn = .waiting
            case .waiting where isBusy: turn = .running
            case .running where !isBusy: return true
            default: break
            }
            return false
        }
    }

    package private(set) var pendingNextTurn: [AgentControlKind: PendingNextTurn] = [:]

    /// 主機回報了新的控制狀態(`status` 是讀取當下的 Agent 狀態)。
    package func reconcile(_ controls: ReportedAgentControls, status: AgentStatus?) {
        for (control, var pending) in pendingNextTurn {
            let value = controls.value(of: control)
            let ended = value == nil || value == pending.target || value != pending.previous || pending.turnEnded(at: status)
            pendingNextTurn[control] = ended ? nil : pending
        }
    }

    /// 聊天換了 session:前一段的提示不算數。
    package func noteSession(_ session: String?) {
        for (control, pending) in pendingNextTurn where pending.session != session { pendingNextTurn[control] = nil }
    }

    /// 這個聊天不再能控制:提示與失敗都收掉。
    package func clearPending() {
        if !pendingNextTurn.isEmpty { pendingNextTurn = [:] }
    }

    package var isSwitching: Bool { active != nil }
    package var switchingPermissionMode: AgentPermissionMode? {
        guard let active, active.control == .permissionMode else { return nil }
        return AgentPermissionMode(transcriptValue: active.target)
    }
    package var isSwitchingPermissionMode: Bool { active?.control == .permissionMode }
    package var isSwitchingModel: Bool { active?.control == .model }
    package var isSwitchingEffort: Bool { active?.control == .effort }
    package var isSwitchingUltracode: Bool { active?.control == .ultracode }
    /// 進行中切換的目標值(只有該控制在切換時有值)。
    package func switchingTarget(of control: AgentControlKind) -> String? { active?.control == control ? active?.target : nil }

    package func clearFailure() { failure = nil }

    /// 對上次失敗的目標再切一次。
    package func retry() async {
        guard let failure, failure.canRetry else { return }
        await switchControl(failure.control, to: failure.target)
    }

    package func switchPermissionMode(_ target: AgentPermissionMode) async {
        guard target.isSwitchable else { return }
        await switchControl(.permissionMode, to: target.rawValue)
    }

    /// 切到目錄裡的模型(送名稱,主機也認模型識別碼)。
    package func switchModel(named name: String) async { await switchControl(.model, to: name) }

    package func switchEffort(_ level: String) async { await switchControl(.effort, to: level.lowercased()) }

    /// 開或關 Ultracode(只用在這個 session)。
    package func switchUltracode(on: Bool) async { await switchControl(.ultracode, to: on ? "on" : "off") }

    private func switchControl(_ control: AgentControlKind, to value: String) async {
        guard let host, active == nil else { return }
        guard !host.isReadOnly else {
            host.setNotice(.readOnlyDevice)
            return
        }
        // 停用原因(離線、等你回覆、主機服務太舊…):一個請求都不送。
        switch control {
        case .permissionMode: guard host.controls.permissionModeLock == nil else { return }
        case .model, .effort: guard host.controls.modelChoiceLock == nil else { return }
        case .ultracode: guard host.controls.ultracodeLock == nil else { return }
        }
        failure = nil
        // 同一項又切換:舊的待生效提示不算數。
        pendingNextTurn[control] = nil
        active = Active(control: control, target: value)
        defer { active = nil }
        do {
            let result = try await host.switchControl(control, to: value)
            guard !Task.isCancelled else { return }
            // 主機重讀的狀態一律是最新的答案(不論成功與否):直接更新顯示。
            host.applySwitched(controls: result.controls)
            // 「下一輪生效」另外記下目標,目前值照主機回報。
            let current = result.controls.value(of: control)
            if result.outcome == .nextTurn, current != nil, current != value {
                let isBusy = host.agentStatus == .working || host.agentStatus == .blocked
                pendingNextTurn[control] = PendingNextTurn(
                    target: value, previous: current, session: host.controlSessionKey, turn: isBusy ? .current : .waiting)
            }
            if let failed = ControlSwitchFailure(result: result) {
                failure = failed
                if failed.kind == .agentUnsupported, control == .model { host.noteModelSwitchUnsupported() }
                host.play(.error)
            } else {
                host.play(.selection)
            }
        } catch is CancellationError {
            return
        } catch let error as HostServiceError {
            switch error {
            case .paneChanged:
                failure = ControlSwitchFailure(control: control, target: value, kind: .paneChanged)
            case .readOnlyDevice:
                failure = ControlSwitchFailure(control: control, target: value, kind: .readOnlyDevice)
                host.setNotice(.readOnlyDevice)
            case .hostServiceUpdateRequired:
                host.noteSwitchNeedsHostUpdate()
                failure = ControlSwitchFailure(control: control, target: value, kind: .hostServiceOutdated)
            default:
                failure = ControlSwitchFailure(control: control, target: value, kind: .requestFailed)
            }
            host.play(.error)
        } catch {
            failure = ControlSwitchFailure(control: control, target: value, kind: .requestFailed)
            host.play(.error)
        }
    }
}
