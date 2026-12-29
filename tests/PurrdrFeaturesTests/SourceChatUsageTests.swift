import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDemo
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 其他對話來源聊天的方案用量(#1712):帶 Pane 查那段對話的帳號;判斷不出帳號、主機太舊各有白話說明。
@MainActor
@Suite("其他對話來源:方案用量")
struct SourceChatUsageTests {
    @Test("可查方案用量的 Agent:其他來源的 Antigravity 沒有(主機沒有依 Pane 的查法,會拿到別的帳號)", arguments: [
        ("claude", false, AgentID?.some(.claude)), ("codex", false, .some(.codex)), ("agy", false, .some(.agy)),
        ("claude", true, .some(.claude)), ("codex", true, .some(.codex)), ("agy", true, nil), ("nimbus-agent", true, nil),
    ])
    func usageAgent(kind: String, fromSource: Bool, expected: AgentID?) {
        #expect(AgentID.planUsageAgent(agentKind: kind, fromSource: fromSource) == expected)
    }

    private static func section(agent: AgentID, paneID: String?) async -> UsageSectionModel {
        let service = DemoHostServiceTransport(host: DemoHost(agentSource: .available))
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), demoHostService: service, makeChannel: ChannelFactory().make)
        hosts.load()
        hosts.enterDemoMode()
        let account = paneID.map(PlanUsageAccount.sourceChat) ?? .host
        let section = hosts.member(for: .demo).usageSection(agents: [agent], account: account)
        section.appeared()
        await section.untilIdle()
        section.disappeared()
        return section
    }

    @Test("Demo:來源聊天的用量是那段對話的,和主機的帳號分開")
    func sourceChatUsage() async throws {
        let host = await Self.section(agent: .claude, paneID: nil)
        let chat = await Self.section(agent: .claude, paneID: "orca:demo-1")

        #expect(try host.entries.element(at: 0).rows.map(\.percent) == [38, 61])
        #expect(try chat.entries.element(at: 0).rows.map(\.percent) == [12, 33])
    }

    @Test("Demo:Codex 來源聊天有每月週期")
    func sourceChatMonthlyUsage() async throws {
        let chat = await Self.section(agent: .codex, paneID: "orca:demo-2")

        #expect(try chat.entries.element(at: 0).rows.map(\.period) == [.month])
    }

    @Test("Demo:判斷不出帳號是說明,不是 0%")
    func unknownAccount() async throws {
        let chat = await Self.section(agent: .claude, paneID: "orca:demo-3")

        #expect(try chat.entries.element(at: 0).state == .unknownAccount)
    }

    @Test("主機太舊:說明更新後才看得到這個聊天的用量", arguments: [AgentID.claude, .codex])
    func hostTooOld(agent: AgentID) {
        let error = HostServiceError.hostServiceUpdateRequired(.agentSourceUsage, installedVersion: "0.30.0")

        #expect(PlanUsageFailure(error, agent: agent) == .sourceUsageHostServiceUpdateRequired)
    }

    @Test("有確認帳號、只是沒有週期:是沒有資料,不說判斷不出帳號", arguments: [String?.some("me@example.com"), nil])
    func accountWithoutPeriods(email: String?) async {
        let service = InMemoryHostService(features: ["agent_source_usage"], handler: { message in
            guard case .usageCodex(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.usageCodexResult(.init(requestId: request.requestId, capturedAt: "2026-12-30T00:00:00Z", periods: [], accountEmail: email))]
        })
        let connection = HTTPSHostConnection(transport: service, deviceToken: { "token" })
        let section = UsageSectionModel(hostName: "Studio Mac", agents: [.codex], display: UsageDisplaySetting()) { agent in
            PlanUsageSource.hostService(
                connection, agent: agent, hostID: "h", hostName: "Studio Mac", account: .sourceChat(paneID: "orca:demo-1"), consent: InMemoryHostWriteConsentStore())
        }
        section.appeared()
        await section.untilIdle()
        section.disappeared()

        #expect(section.entries.map(\.state) == [email == nil ? .unknownAccount : .noData])
    }
}
