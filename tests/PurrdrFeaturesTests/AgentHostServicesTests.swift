#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 主機能力對照表(#443、#686):依 Agent 種類與連線方式決定方案用量、slash 探索、啟動器、恢復 session。
/// SSH 的接線(方案用量、slash 的 SSH 腳本來源)已刪除(#783),來源一律經主機服務。
@MainActor
@Suite("主機能力對照表 AgentHostCapabilities")
struct AgentHostServicesTests {
    @Test("方案用量 Agent 與 planUsageKey 互相對應(維持舊識別碼)")
    func planUsageKeys() {
        #expect(AgentID.claude.planUsageKey == "claudeCode")
        #expect(AgentID.agy.planUsageKey == "antigravity")
        #expect(AgentID.codex.planUsageKey == "codex")
        for agent in AgentHostCapabilities.planUsageAgents {
            #expect(AgentID(planUsageKey: agent.planUsageKey) == agent)
        }
        #expect(AgentID(planUsageKey: "grok") == nil)
    }

    /// 每個 Agent × 連線方式一列(風格同 `TranscriptDialectContractTests`):預期的能力,與實際接線一致。
    struct Row: Sendable, CustomTestStringConvertible {
        var agent: AgentID
        var connection: AgentHostConnectionKind
        var expected: AgentHostCapabilities
        var testDescription: String { "\(agent.canonicalName) over \(connection)" }
    }

    nonisolated static let rows: [Row] = {
        func caps(
            _ usage: Bool, _ writes: Bool, _ status: Bool, _ slash: Bool, _ launcher: Bool, resume: AgentHostCapabilities.Resume = .none
        ) -> AgentHostCapabilities {
            AgentHostCapabilities(
                planUsage: usage, planUsageWritesHost: writes, sessionStatus: status, slashDiscovery: slash, launcher: launcher, resume: resume)
        }
        // 恢復 session:Claude Code、Codex 由主機服務／續接參數列出並恢復;Antigravity 只有旗標,兩種連線都送得出去(HTTPS 走 agent.start 的 args,#795)。
        let listed = AgentHostCapabilities.Resume(listsSessions: true, resumesSession: true, continuesLast: false)
        let flagOnly = AgentHostCapabilities.Resume(listsSessions: false, resumesSession: true, continuesLast: true)
        var rows: [Row] = []
        for connection in AgentHostConnectionKind.allCases {
            let ssh = connection != .https
            rows.append(Row(agent: .claude, connection: connection, expected: caps(true, ssh, true, true, false, resume: listed)))
            rows.append(Row(agent: .codex, connection: connection, expected: caps(true, false, false, false, true, resume: listed)))
            rows.append(Row(agent: .agy, connection: connection, expected: caps(true, true, ssh, false, false, resume: flagOnly)))
            for other in [AgentID.other("grok"), .gemini, .other("x")] {
                rows.append(Row(agent: other, connection: connection, expected: .none))
            }
        }
        return rows
    }()

    @Test("能力表逐列", arguments: rows)
    func capabilityTable(row: Row) {
        #expect(AgentHostCapabilities.resolve(row.agent, over: row.connection) == row.expected)
    }

    @Test("恢復 session 能力:每個 Agent × 每種連線方式,與設定檔的 session 組一致", arguments: AgentID.allCases + [AgentID.other("x")], AgentHostConnectionKind.allCases)
    func resumeTable(agent: AgentID, connection: AgentHostConnectionKind) {
        let resume = AgentHostCapabilities.resolve(agent, over: connection).resume
        let session = AgentCatalog.profile(for: agent).session
        #expect(resume.listsSessions == (session.resumeKind != nil))
        #expect(resume.listsSessions == agent.supportsResume)
        // 旗標式恢復兩種連線都能送(SSH 的啟動參數、HTTPS 的 args);沒有旗標的種類沒有。
        #expect(resume.resumesSession == (session.resumeKind != nil || session.resumeConversationFlag != nil))
        #expect(resume.continuesLast == (session.continueFlag != nil))
    }

    @Test("方案用量說明文字:每個有方案用量的 Agent 一份,產品名稱與設定檔一致")
    func planUsageCopyTable() {
        for agent in AgentHostCapabilities.planUsageAgents {
            let copy = agent.planUsageCopy
            #expect(agent.planUsageName == AgentCatalog.profile(for: agent).presentation.displayName)
            if AgentHostCapabilities.resolve(agent, over: .ssh).planUsageWritesHost {
                #expect(copy.consentMessage("u").contains(agent.planUsageName), "\(agent.canonicalName)")
                #expect(copy.settingsChangedMessage().contains(agent.planUsageName))
                #expect(copy.unsafeToChangeMessage().contains(agent.planUsageName))
                #expect(copy.settingsTooLargeMessage().contains(agent.planUsageName))
            }
        }
        #expect(AgentID.claude.planUsageShortName == "Claude")
        #expect(AgentID.agy.planUsageShortName == "Antigravity")
        #expect(AgentID.codex.planUsageShortName == "Codex")
    }
}
#endif
