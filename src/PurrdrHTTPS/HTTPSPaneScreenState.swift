import Foundation
import PurrdrCore

/// 讀 Pane 畫面上由主機判讀的項目(`pane.screen_state`,raychiutw/purrdr.host#347、purrdr.ios#1401):
/// SSH 主機經橋接與 HTTPS、中繼共用。判讀與去重都在主機,app 只讀結構化欄位。
extension HTTPSHostConnection {
    public func paneScreenState(paneID: String, want: [ScreenStateItem]) async throws -> ReportedScreenState {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        guard HostServiceFeature.paneScreenState.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.paneScreenState, installedVersion: welcome.hostServiceVersion)
        }
        let items: [HostServiceProtocol.ScreenStateItem] = want.map {
            switch $0 {
            case .livePreview: .livePreview
            case .suggestion: .suggestion
            }
        }
        let reply = try await exchange(feature: "pane.screen_state") { .paneScreenState(.init(requestId: $0, paneId: paneID, want: items)) }
        guard case .paneScreenStateResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return ReportedScreenState(result)
    }
}
