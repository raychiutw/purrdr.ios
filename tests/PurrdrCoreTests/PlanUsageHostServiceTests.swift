import Foundation
import PurrdrCore
import Testing

/// 主機服務方案用量(ADR-0023):三種 Agent 的回應換成同一份 `PlanUsage`,不分 SSH 或 HTTPS。
@Suite("方案用量:主機服務回應換成 PlanUsage")
struct PlanUsageHostServiceTests {
    private static let now = Date(timeIntervalSince1970: 1_795_320_000)

    @Test("Claude:成功時有週期、擷取時間與帳號,不是 stale")
    func claudeSucceeded() throws {
        let result = HostServiceProtocol.UsageClaudeResult(
            requestId: "r", installed: true, capturedAt: "2026-12-01T03:00:00Z",
            periods: [
                .init(kind: .fiveHour, usedPercentage: 26, resetsAt: "2026-12-01T05:30:00Z"),
                .init(kind: .week, usedPercentage: 41),
            ],
            accountEmail: "user@example.com", accountWorkspace: "Example Team")

        let usage = try #require(PlanUsage(claudeResult: result, now: Self.now))

        #expect(usage.periods.map(\.kind) == [.fiveHour, .week])
        #expect(try usage.periods.element(at: 0).usedPercentage == 26)
        #expect(try usage.periods.element(at: 0).resetsAt == Date(timeIntervalSince1970: 1_796_103_000))
        #expect(usage.capturedAt == Date(timeIntervalSince1970: 1_796_094_000))
        #expect(!usage.isStale)
        #expect(usage.account == PlanUsage.Account(email: "user@example.com", workspace: "Example Team"))
    }

    @Test("Claude:這次查詢失敗回上次的值(stale),保留上次的時間")
    func claudeStale() throws {
        let result = HostServiceProtocol.UsageClaudeResult(
            requestId: "r", installed: true, capturedAt: "2026-12-01T03:00:00Z",
            periods: [.init(kind: .week, usedPercentage: 41)], stale: true)

        let usage = try #require(PlanUsage(claudeResult: result, now: Self.now))

        #expect(usage.isStale)
        #expect(usage.capturedAt == Date(timeIntervalSince1970: 1_796_094_000))
        #expect(usage.account == nil)
    }

    @Test("沒有週期是沒有資料;不認得的週期種類略過,不當成每週")
    func emptyOrUnrecognizedPeriods() throws {
        let empty = HostServiceProtocol.UsageCodexResult(requestId: "r", capturedAt: "2026-12-01T03:00:00Z", periods: [])
        #expect(PlanUsage(codexResult: empty, now: Self.now) == nil)

        let mixed = HostServiceProtocol.UsageCodexResult(
            requestId: "r", capturedAt: "2026-12-01T03:00:00Z",
            periods: [.init(kind: .unrecognized, usedPercentage: 99), .init(kind: .fiveHour, usedPercentage: 10)])
        let usage = try #require(PlanUsage(codexResult: mixed, now: Self.now))
        #expect(usage.periods.map(\.kind) == [.fiveHour])
    }

    @Test("約 30 天的週期是每月,不併進每週")
    func monthlyPeriod() throws {
        let result = HostServiceProtocol.UsageCodexResult(
            requestId: "r", capturedAt: "2026-12-01T03:00:00Z", periods: [.init(kind: .month, usedPercentage: 12)])
        #expect(try #require(PlanUsage(codexResult: result, now: Self.now)).periods.map(\.kind) == [.month])
    }

    @Test("沒有擷取時間時用現在")
    func missingCapturedAtUsesNow() throws {
        let result = HostServiceProtocol.UsageClaudeResult(
            requestId: "r", installed: true, capturedAt: nil, periods: [.init(kind: .week, usedPercentage: 5)])
        #expect(try #require(PlanUsage(claudeResult: result, now: Self.now)).capturedAt == Self.now)
    }

    @Test("Antigravity:群組與週期對應,目前模型決定使用中的群組")
    func antigravity() throws {
        let result = HostServiceProtocol.UsageAntigravityResult(
            requestId: "r", wrapperActive: true, antigravityFound: true, capturedAt: "2026-12-01T08:00:00Z",
            periods: [
                .init(group: .gemini, kind: .fiveHour, usedPercentage: 12.5, resetsAt: "2026-12-01T12:00:00Z"),
                .init(group: .thirdParty, kind: .week, usedPercentage: 40.5),
                .init(group: .unrecognized, kind: .week, usedPercentage: 1),
            ],
            model: "Gemini 4 Argon (Medium)")

        let usage = try #require(PlanUsage(antigravityResult: result, now: Self.now))

        #expect(usage.periods.map(\.group) == [.gemini, .thirdParty])
        #expect(usage.periods.map(\.kind) == [.fiveHour, .week])
        #expect(usage.activeGroup == .gemini)
    }

    @Test("Antigravity:還沒有用量(包裝剛裝好)是沒有資料")
    func antigravityEmpty() {
        let result = HostServiceProtocol.UsageAntigravityResult(
            requestId: "r", wrapperActive: true, antigravityFound: true, periods: [])
        #expect(PlanUsage(antigravityResult: result, now: Self.now) == nil)
    }

    @Test("重置時間已過的週期標示已重置,沒有重置時間的不算")
    func periodHasReset() {
        let past = PlanUsage.Period(kind: .fiveHour, usedPercentage: 80, resetsAt: Self.now.addingTimeInterval(-1))
        let future = PlanUsage.Period(kind: .fiveHour, usedPercentage: 80, resetsAt: Self.now.addingTimeInterval(60))
        let unknown = PlanUsage.Period(kind: .week, usedPercentage: 80, resetsAt: nil)
        #expect(past.hasReset(at: Self.now))
        #expect(!future.hasReset(at: Self.now))
        #expect(!unknown.hasReset(at: Self.now))
    }

    @Test("同一個帳號才合併:email 與工作區都相同;認不出來(沒有 email)不合併")
    func sameAccount() {
        let team = PlanUsage.Account(email: "a@example.com", workspace: "Team")
        #expect(team.isSameAccount(as: .init(email: "A@example.com", workspace: "Team")))
        #expect(!team.isSameAccount(as: .init(email: "a@example.com", workspace: "Other")))
        #expect(!team.isSameAccount(as: .init(email: "b@example.com", workspace: "Team")))
        #expect(!PlanUsage.Account(email: nil, workspace: "Team").isSameAccount(as: .init(email: nil, workspace: "Team")))
    }

    @Test("主機服務 0.29.1 起的方案用量:更舊的主機沒有 refresh、帳號與 Antigravity")
    func planUsageAPIVersion() {
        #expect(HostServiceRequirement.isSatisfied(by: "0.29.1"))
        #expect(!HostServiceRequirement.isSatisfied(by: "0.29.0"))
    }
}
