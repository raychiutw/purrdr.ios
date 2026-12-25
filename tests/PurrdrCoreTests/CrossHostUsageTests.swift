import Foundation
import PurrdrCore
import Testing

/// 帳號與設定的跨主機用量(ADR-0023):同一個帳號合併、不同帳號各列、連不上顯示上次的值。
@Suite("跨主機用量:合併、挑主機、email 縮寫")
struct CrossHostUsageTests {
    private static let early = Date(timeIntervalSince1970: 1_795_320_000)
    private static let late = Date(timeIntervalSince1970: 1_795_320_600)

    private func reading(
        _ hostID: String, _ agent: AgentID = .claude, email: String? = "a@example.com", workspace: String? = "Team",
        percent: Double = 10, at capturedAt: Date = early, connected: Bool = true, stale: Bool = false
    ) -> HostUsageReading {
        let account = (email != nil || workspace != nil) ? PlanUsage.Account(email: email, workspace: workspace) : nil
        let usage = PlanUsage(
            periods: [.init(kind: .fiveHour, usedPercentage: percent, resetsAt: nil)], capturedAt: capturedAt, isStale: stale,
            account: account)
        return HostUsageReading(hostID: hostID, agent: agent, usage: usage, isConnected: connected)
    }

    @Test("同 Agent、同 email(不分大小寫)、同工作區合併成一列,取較新的值")
    func mergesSameAccountTakingNewer() throws {
        let merged = CrossHostUsage.merge([
            reading("h1", percent: 29, at: Self.early),
            reading("h2", email: "A@Example.com", percent: 26, at: Self.late),
        ])

        let only = try #require(merged.first)
        #expect(merged.count == 1)
        #expect(only.usage.periods.first?.usedPercentage == 26)
        #expect(only.hostIDs == ["h1", "h2"])
    }

    @Test("沒有 email 不合併")
    func noEmailIsNotMerged() {
        let merged = CrossHostUsage.merge([reading("h1", email: nil), reading("h2", email: nil)])

        #expect(merged.count == 2)
    }

    @Test("不同帳號、不同工作區、不同 Agent 各列,不加總")
    func differentAccountsStaySeparate() {
        let merged = CrossHostUsage.merge([
            reading("h1", email: "a@example.com", percent: 10),
            reading("h2", email: "b@example.com", percent: 20),
            reading("h3", email: "a@example.com", workspace: "Other", percent: 30),
            reading("h4", .codex, email: "a@example.com", percent: 40),
        ])

        #expect(merged.count == 4)
        #expect(Set(merged.compactMap { $0.usage.periods.first?.usedPercentage }) == [10, 20, 30, 40])
    }

    @Test("較新的值來自連不上的主機:標為上次的值")
    func lastKnownWhenNewestHostIsOffline() throws {
        let merged = CrossHostUsage.merge([reading("h1", at: Self.late, connected: false)])

        #expect(try #require(merged.first).isLastKnown)
    }

    @Test("查詢失敗回的 stale 值也標為上次的值;連得上的新值不標")
    func lastKnownWhenStaleOnlyForStale() throws {
        let stale = CrossHostUsage.merge([reading("h1", stale: true)])
        let fresh = CrossHostUsage.merge([reading("h1")])

        #expect(try #require(stale.first).isLastKnown)
        #expect(try #require(fresh.first).isLastKnown == false)
    }

    @Test("下拉時每個帳號只挑一台已連線的主機")
    func refreshPicksOneConnectedHostPerAccount() {
        let targets = CrossHostUsage.refreshTargets([
            reading("h1", connected: false), reading("h2"), reading("h3"),
            reading("h4", .codex, email: "b@example.com"),
        ])

        #expect(targets.map(\.hostID) == ["h2", "h4"])
        #expect(targets.map(\.agent) == [.claude, .codex])
    }

    @Test("下拉時沒有 email 的主機各自查;帳號沒有已連線的主機就不查")
    func refreshQueriesEachUnknownAccountAndSkipsOfflineAccounts() {
        let targets = CrossHostUsage.refreshTargets([
            reading("h1", email: nil), reading("h2", email: nil), reading("h3", email: "off@example.com", connected: false),
        ])

        #expect(targets.map(\.hostID) == ["h1", "h2"])
    }

    @Test("帳號 id:合併後的帳號同一個 id,不同帳號不同")
    func accountIDIsStable() throws {
        let merged = CrossHostUsage.merge([
            reading("h1", email: "a@example.com"), reading("h2", email: "A@example.com"), reading("h3", email: "b@example.com"),
        ])

        #expect(merged.count == 2)
        #expect(try merged.element(at: 0).id != merged.element(at: 1).id)
        #expect(try merged.element(at: 0).id == "claude|a@example.com|Team")
    }

    @Test("email 預設縮寫:只留第一個字與網域,不帶 @ 的全遮")
    func masksEmail() {
        #expect(CrossHostUsage.maskedEmail("raychiu@example.com") == "r•••@example.com")
        #expect(CrossHostUsage.maskedEmail("nodomain") == "•••")
    }
}
