import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

extension PlanUsageSource {
    /// 經主機服務讀方案用量(ADR-0023):Claude、Codex 走 API,不需改使用者的設定;Antigravity 讀 status line 包裝存下的額度,
    /// 安裝與還原經 `antigravity_usage.*`(同意記在 `consent`)。打開與面板出現時照主機的節流,下拉一律查(`readManually`)。
    /// 主機服務比 0.12.0 舊時讀取丟 `HostServiceError.hostServiceUpdateRequired`,畫面顯示「請更新主機服務」。
    static func hostService(
        _ connection: HTTPSHostConnection, agent: AgentID, hostID: String, hostName: String,
        consent: any HostWriteConsentStore, now: @escaping @Sendable () -> Date = Date.init
    ) -> PlanUsageSource? {
        switch agent {
        case .codex:
            return PlanUsageSource(
                cost: .transfer,
                readManually: { PlanUsage(codexResult: try await connection.codexUsage(refresh: true), now: now()) },
                read: { PlanUsage(codexResult: try await connection.codexUsage(), now: now()) })
        case .claude:
            return PlanUsageSource(
                cost: .transfer,
                readManually: { try await readClaudeUsage(connection, refresh: true, now: now()) },
                read: { try await readClaudeUsage(connection, refresh: false, now: now()) })
        case .agy:
            let feature = AntigravityPlanUsageHost.feature.id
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
    private static func readClaudeUsage(_ connection: HTTPSHostConnection, refresh: Bool, now: Date) async throws -> PlanUsage? {
        try await connection.requireHostService(.planUsageAPI)
        return PlanUsage(claudeResult: try await connection.claudeUsage(refresh: refresh), now: now)
    }
}
