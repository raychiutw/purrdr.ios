import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 方案用量查誰的帳號。
package enum PlanUsageAccount: Equatable, Sendable {
    /// 這台主機上 Agent 登入的帳號。
    case host
    /// 其他對話來源那段對話用的帳號(只有主機能依 Pane 查的 Agent)。
    case sourceChat(paneID: String)

    var paneID: String? {
        if case .sourceChat(let paneID) = self { paneID } else { nil }
    }
}

extension AgentID {
    /// 其他對話來源的聊天能不能查它的方案用量:`usage.antigravity` 沒有 `pane_id`,查到的會是主機的帳號。
    var hasSourceChatUsage: Bool { self != .agy }
}

extension PlanUsageSource {
    /// 經主機服務讀方案用量(ADR-0023):Claude、Codex 走 API,不需改使用者的設定;Antigravity 讀 status line 包裝存下的額度,
    /// 安裝與還原經 `antigravity_usage.*`(同意記在 `consent`)。打開與面板出現時照主機的節流,下拉一律查(`readManually`)。
    /// 主機服務比 0.12.0 舊時讀取丟 `HostServiceError.hostServiceUpdateRequired`,畫面顯示「請更新主機服務」。
    /// 其他對話來源的聊天(`account`)查那段對話用的帳號;主機判斷不出帳號時讀到 `nil`,認得帳號但沒有週期是沒有週期的用量。
    static func hostService(
        _ connection: HTTPSHostConnection, agent: AgentID, hostID: String, hostName: String, account: PlanUsageAccount = .host,
        consent: any HostWriteConsentStore, now: @escaping @Sendable () -> Date = Date.init
    ) -> PlanUsageSource? {
        let paneID = account.paneID
        let isSourceChat = paneID != nil
        if isSourceChat, !agent.hasSourceChatUsage { return nil }
        switch agent {
        case .codex:
            return PlanUsageSource(
                cost: .transfer, isSourceChat: isSourceChat,
                readManually: { try await readCodexUsage(connection, refresh: true, paneID: paneID, now: now()) },
                read: { try await readCodexUsage(connection, refresh: false, paneID: paneID, now: now()) })
        case .claude:
            return PlanUsageSource(
                cost: .transfer, isSourceChat: isSourceChat,
                readManually: { try await readClaudeUsage(connection, refresh: true, paneID: paneID, now: now()) },
                read: { try await readClaudeUsage(connection, refresh: false, paneID: paneID, now: now()) })
        case .agy:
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

    private static func readCodexUsage(
        _ connection: HTTPSHostConnection, refresh: Bool, paneID: String?, now: Date
    ) async throws -> PlanUsage? {
        let result = try await connection.codexUsage(refresh: refresh, paneID: paneID)
        return PlanUsage(codexResult: result, now: now)
            // Codex 判斷不出帳號時也帶現在時間,只能看帳號欄位。
            ?? withoutPeriods(paneID: paneID, hasAccount: result.accountEmail != nil || result.accountWorkspace != nil,
                              email: result.accountEmail, workspace: result.accountWorkspace, now: now)
    }

    /// Claude 直接走 API(主機服務 0.19.0 起);更舊的主機不讀舊包裝,請使用者更新主機服務。
    private static func readClaudeUsage(
        _ connection: HTTPSHostConnection, refresh: Bool, paneID: String?, now: Date
    ) async throws -> PlanUsage? {
        try await connection.requireHostService(.planUsageAPI)
        let result = try await connection.claudeUsage(refresh: refresh, paneID: paneID)
        return PlanUsage(claudeResult: result, now: now)
            // 主機判斷不出帳號時不帶帳號與 `captured_at`。
            ?? withoutPeriods(
                paneID: paneID, hasAccount: result.accountEmail != nil || result.accountWorkspace != nil || result.capturedAt != nil,
                email: result.accountEmail, workspace: result.accountWorkspace, now: now)
    }

    /// 其他來源聊天認得帳號、只是沒有任何週期:是沒有資料,不是判斷不出帳號。主機帳號的查詢照舊是 `nil`。
    private static func withoutPeriods(
        paneID: String?, hasAccount: Bool, email: String?, workspace: String?, now: Date
    ) -> PlanUsage? {
        guard paneID != nil, hasAccount else { return nil }
        return PlanUsage(periods: [], capturedAt: now, account: .init(email: email, workspace: workspace))
    }
}
