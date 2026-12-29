import Foundation
import PurrdrCore

/// 讀 Pane 的 Agent 控制狀態(`agent.controls`,raychiutw/purrdr.host#344、purrdr.ios#1401):
/// SSH 主機經橋接與 HTTPS、中繼共用。優先序與畫面判讀都在主機,app 只讀結構化欄位。
///
/// 其他對話來源(raychiutw/purrdr.host#523):能不能對那個 Pane 送由呼叫端看 `agent_source_controls`;
/// 它的請求不需要 herdr 的 `agent_controls`、`agent_controls_switch`,所以這裡有任一個就送。
/// vendored 協定還沒有 `next_turn` 與 `controls.model_options`:`next_turn` 目前解成 `unrecognized`(當沒切到),
/// `model_options` 被略過(只顯示目前模型)。主機協定同步後改用產生的型別,在 `AgentControlSwitchResult(wire)` 與
/// `ReportedAgentControls` 的兩個 wire 建構式補上。同步時也要讓 `hello` 送 `accepts_agent_source_controls`
/// (主機只對宣告它的連線列出 `agent_source_controls`、回 `next_turn` 與 `model_options`),三者一起上。
extension HTTPSHostConnection {
    public func agentControls(paneID: String) async throws -> ReportedAgentControls {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        guard Self.advertises(.agentControls, in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.agentControls, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await exchange(feature: "agent.controls") { .agentControls(.init(requestId: $0, paneId: paneID)) }
        guard case .agentControlsResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return ReportedAgentControls(result)
    }
}

/// 由主機切換模型、effort、權限模式(`agent.controls.switch`,raychiutw/purrdr.host#345、purrdr.ios#1407):
/// 主機送按鍵、讀畫面確認並回報結果,app 只讀結構化的結果。沒宣告 `agent_controls_switch` 就丟更新主機服務,不退回送鍵。
extension HTTPSHostConnection {
    public func switchAgentControl(paneID: String, control: AgentControlKind, value: String, expecting: SendExpectation) async throws -> AgentControlSwitchResult {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        guard Self.advertises(.agentControlsSwitch, in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.agentControlsSwitch, installedVersion: welcome.hostServiceVersion)
        }
        // Ultracode 另要主機宣告 `agent_controls_ultracode`:沒有就不送(舊主機不認得這個 control)。
        if control == .ultracode, !HostServiceFeature.agentControlsUltracode.isAdvertised(in: welcome.features) {
            throw HostServiceError.hostServiceUpdateRequired(.agentControlsUltracode, installedVersion: welcome.hostServiceVersion)
        }
        let wireControl: HostServiceProtocol.AgentSwitchControl = switch control {
        case .model: .model
        case .effort: .effort
        case .permissionMode: .permissionMode
        case .ultracode: .ultracode
        }
        let reply = try await exchange(feature: "agent.controls.switch") {
            .agentControlsSwitch(.init(requestId: $0, paneId: paneID, control: wireControl, value: value, expectedSession: expecting.session))
        }
        guard case .agentControlsSwitchResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return AgentControlSwitchResult(result)
    }
}

extension HTTPSHostConnection {
    /// herdr 的旗標,或代表其他對話來源也能用的 `agent_source_controls`。
    fileprivate static func advertises(_ herdrFeature: HostServiceFeature, in features: [String]?) -> Bool {
        herdrFeature.isAdvertised(in: features) || HostServiceFeature.agentSourceControls.isAdvertised(in: features)
    }
}
