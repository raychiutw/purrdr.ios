import Foundation
import PurrdrCore

/// 讀 Pane 的 Agent 控制狀態(`agent.controls`,raychiutw/purrdr.host#344、purrdr.ios#1401):
/// SSH 主機經橋接與 HTTPS、中繼共用。優先序與畫面判讀都在主機,app 只讀結構化欄位。
extension HTTPSHostConnection: AgentControlsReading {
    public func agentControls(paneID: String) async throws -> ReportedAgentControls {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        guard HostServiceFeature.agentControls.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.agentControls, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await exchange(feature: "agent.controls") { .agentControls(.init(requestId: $0, paneId: paneID)) }
        guard case .agentControlsResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return ReportedAgentControls(result)
    }
}
