import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 所有主機用量頁的 model(ADR-0023):同一帳號合併、連不上顯示上次的值、下拉每個帳號只查一台。
@MainActor
@Suite("所有主機用量 model")
struct CrossHostUsageModelTests {
    private static let studioID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private static let laptopID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!
    private static let studio = HostSelection.host(studioID)
    private static let laptop = HostSelection.host(laptopID)
    private static let hosts = [HostOption(id: studio, name: "Studio"), HostOption(id: laptop, name: "Laptop")]
    private static let early = Date(timeIntervalSince1970: 1_795_320_000)
    private static let late = Date(timeIntervalSince1970: 1_795_320_600)

    private func usage(email: String?, percent: Double, at capturedAt: Date) -> PlanUsage {
        PlanUsage(
            periods: [.init(kind: .fiveHour, usedPercentage: percent, resetsAt: nil)], capturedAt: capturedAt,
            account: email.map { PlanUsage.Account(email: $0, workspace: nil) })
    }

    /// 腳本化的讀取:依主機回傳設定的用量或丟錯,並記下每次呼叫。
    private final class Script: @unchecked Sendable {
        var results: [HostSelection: Result<PlanUsage?, any Error>] = [:]
        var calls: [(host: HostSelection, manually: Bool)] = []
        struct Offline: Error {}
    }

    private func model(_ script: Script, cache: CrossHostUsageCache = CrossHostUsageCache(), hasSource: Bool = true) -> CrossHostUsageModel {
        CrossHostUsageModel(
            hosts: Self.hosts, agents: [.claude], hasSource: { _, _ in hasSource },
            read: { host, _, manually in
                script.calls.append((host, manually))
                return try (script.results[host] ?? .success(nil)).get()
            },
            cache: cache)
    }

    @Test("兩台主機登入同一個帳號:合併成一列,取較新的值,列出兩台主機名稱")
    func mergesSameAccountAcrossHosts() async throws {
        let script = Script()
        script.results[Self.studio] = .success(usage(email: "a@example.com", percent: 29, at: Self.early))
        script.results[Self.laptop] = .success(usage(email: "a@example.com", percent: 26, at: Self.late))
        let model = model(script)

        await model.load()

        let only = try #require(model.accounts.first)
        #expect(model.accounts.count == 1)
        #expect(only.usage.periods.first?.usedPercentage == 26)
        #expect(model.hostNames(of: only) == ["Studio", "Laptop"])
    }

    @Test("沒有任何來源:hasSource 為 false,不讀取")
    func noSource() async {
        let script = Script()
        let model = model(script, hasSource: false)

        await model.load()

        #expect(model.hasSource == false)
        #expect(script.calls.isEmpty)
        #expect(model.accounts.isEmpty)
    }

    @Test("沒有資料(Agent 還沒回報過)的主機不列")
    func noDataIsNotListed() async {
        let script = Script()
        script.results[Self.studio] = .success(nil)
        let model = model(script)

        await model.load()

        #expect(model.accounts.isEmpty)
    }

    @Test("連不上時顯示上次的值並標為上次的值")
    func keepsLastValueWhenOffline() async throws {
        let script = Script()
        script.results[Self.studio] = .success(usage(email: "a@example.com", percent: 30, at: Self.early))
        let cache = CrossHostUsageCache()
        await model(script, cache: cache).load()

        script.results[Self.studio] = .failure(Script.Offline())
        let reopened = model(script, cache: cache)
        await reopened.load()

        let only = try #require(reopened.accounts.first)
        #expect(only.usage.periods.first?.usedPercentage == 30)
        #expect(only.isLastKnown)
    }

    @Test("下拉:同一帳號只手動查一台已連線的主機")
    func refreshQueriesOneHostPerAccount() async {
        let script = Script()
        script.results[Self.studio] = .success(usage(email: "a@example.com", percent: 29, at: Self.early))
        script.results[Self.laptop] = .success(usage(email: "a@example.com", percent: 26, at: Self.late))
        let model = model(script)
        await model.load()
        script.calls = []

        await model.refresh()

        #expect(script.calls.count == 1)
        #expect(script.calls.first?.manually == true)
    }

    @Test("範例讀數(Demo):不經任何主機讀取就列出,hasSource 為 true")
    func samplesNeedNoHost() async {
        let sample = CrossHostUsageModel.Sample(
            hostName: "Demo Studio",
            reading: HostUsageReading(
                hostID: "demo", agent: .claude, usage: usage(email: "demo@example.com", percent: 42, at: Self.early), isConnected: true))
        let model = CrossHostUsageModel(
            hosts: [], agents: [.claude], hasSource: { _, _ in false }, read: { _, _, _ in nil }, samples: [sample])

        await model.load()

        #expect(model.hasSource)
        #expect(model.accounts.count == 1)
    }

    @Test("Demo 範例讀數的主機名與聊天列表的範例主機一致(Studio Mac、Build Box)")
    func demoSamplesUseCompanionHostNames() {
        let names = Set(CrossHostUsageModel.demoSamples(now: Self.early).map(\.hostName))
        #expect(names == ["Studio Mac", "Build Box"])
    }
}
