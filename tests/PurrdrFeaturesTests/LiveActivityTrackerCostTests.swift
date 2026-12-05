#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 即時動態追蹤器每次重算的成本(#923 後續 A、B)。追蹤器一次重算 = 一次 `agentRows`(整份投影含每列標題)。
@MainActor
@Suite("即時動態追蹤器的重算成本")
struct LiveActivityTrackerCostTests {
    static let studio = HostSelection.host(UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!)

    static func model(agents count: Int) async -> (MergedAgentListModel, UnreadPinnedTests.Host) {
        let clock = MarkerClock(UnreadPinnedTests.t0)
        let host = await UnreadPinnedTests.host(studio, clock: clock, snapshots: [{ SnapshotEdit.scale(agents: count, in: &$0) }])
        let merged = UnreadPinnedTests.merged([host])
        await merged.load()
        return (merged, host)
    }

    static func milliseconds(_ body: () -> Void) -> Double {
        let start = ContinuousClock.now
        body()
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test("量測:每次重算整份投影的耗時(50／200 列)", arguments: [50, 200])
    func projectionCost(count: Int) async {
        let (merged, host) = await Self.model(agents: count)
        #expect(merged.agentRows.count == count)
        var times: [Double] = []
        for round in 0..<20 {
            // 每次只改一列的預覽文字(Agent 工作中預覽頻繁更新的情況),模擬一次更新後追蹤器的重算。
            host.source.list.previews = ["w\(round):p\(round)": MessagePreview(text: "更新 \(round)", date: UnreadPinnedTests.t0, isFromUser: false)]
            times.append(Self.milliseconds { _ = merged.agentRows })
        }
        times.sort()
        print("MEASURE-A agents=\(count) median=\(times[10]) ms min=\(times[0]) max=\(times[19])")
    }

    @Test("量測:標題判斷(isDefaultTerminalTitle)每列成本")
    func titleCost() {
        let samples = ["整理植物照片的標籤", "Fix the login bug in AuthController", "claude --resume abc", "build a thing 1234abcd-ef01 x", "規劃天氣小工具"]
        let session = AgentCatalog.profile(forHerdrName: "claude").session
        let n = 20_000
        let elapsed = Self.milliseconds {
            for i in 0..<n { _ = session.title(sessionTitle: nil, terminalTitle: samples[i % samples.count]) }
        }
        print("MEASURE-B per-call=\(elapsed / Double(n) * 1000) us total=\(elapsed) ms for \(n)")
    }
}
#endif
