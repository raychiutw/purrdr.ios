import Foundation
import PurrdrCore
import PurrdrHTTPS

extension PlanUsageSource {
    /// 經主機服務讀方案用量(ADR-0023):Claude、Codex 走 API,不需改使用者的設定;Antigravity 讀 status line 包裝存下的額度,
    /// 安裝與還原經 `antigravity_usage.*`(同意記在 `consent`)。打開與面板出現時照主機的節流,下拉一律查(`readManually`)。
    /// 主機服務比 0.12.0 舊時讀取丟 `HostServiceError.hostServiceUpdateRequired`,畫面顯示「請更新主機服務」。
    /// `paneID` 是其他對話來源的聊天(只有 Claude、Codex):查那段對話用的帳號,回空的代表判斷不出來。
    static func hostService(
        _ connection: HTTPSHostConnection, agent: AgentID, hostID: String, hostName: String, paneID: String? = nil,
        consent: any HostWriteConsentStore, now: @escaping @Sendable () -> Date = Date.init
    ) -> PlanUsageSource? {
        switch agent {
        case .codex:
            return PlanUsageSource(
                cost: .transfer, asksForPane: paneID != nil,
                readManually: { PlanUsage(codexResult: try await connection.codexUsage(refresh: true, paneID: paneID), now: now()) },
                read: { PlanUsage(codexResult: try await connection.codexUsage(paneID: paneID), now: now()) })
        case .claude:
            return PlanUsageSource(
                cost: .transfer, asksForPane: paneID != nil,
                readManually: { try await readClaudeUsage(connection, refresh: true, paneID: paneID, now: now()) },
                read: { try await readClaudeUsage(connection, refresh: false, paneID: paneID, now: now()) })
        // `usage.antigravity` 沒有 `pane_id`:其他來源的聊天拿到的會是主機的帳號,不提供。
        case .agy where paneID == nil:
            let feature = HostWriteFeatureID.antigravityUsage
            let hostWrite = PlanUsageHostWrite(
                isGranted: { consent.isGranted(feature, host: hostID) },
                inspect: {
                    let status = try await connection.antigravityUsageStatus()
                    guard status.supported else { throw PlanUsageError.antigravityUnsupported }
                    guard status.antigravityFound else { throw PlanUsageError.antigravityNotFound }
                    return hostName
                },
                install: {
                    _ = try await connection.installAntigravityUsage()
                    consent.grant(feature, host: hostID)
                },
                restore: {
                    _ = try await connection.removeAntigravityUsage()
                    consent.revoke(feature, host: hostID)
                })
            return PlanUsageSource(cost: .transfer, hostWrite: hostWrite) {
                PlanUsage(antigravityResult: try await connection.antigravityUsage(), now: now())
            }
        default:
            return nil
        }
    }

    /// Claude 直接走 API(主機服務 0.19.0 起);更舊的主機不讀舊包裝,請使用者更新主機服務。
    private static func readClaudeUsage(
        _ connection: HTTPSHostConnection, refresh: Bool, paneID: String?, now: Date
    ) async throws -> PlanUsage? {
        try await connection.requireHostService(.planUsageAPI)
        return PlanUsage(claudeResult: try await connection.claudeUsage(refresh: refresh, paneID: paneID), now: now)
    }
}
