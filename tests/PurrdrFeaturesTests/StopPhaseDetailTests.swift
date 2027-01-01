import PurrdrAgentFeatures
import Testing

@testable import PurrdrFeatures

/// 「已要求停止」的說明:沒有 herdr Pane 的對話,主機的停止會連背景工作一起停、排隊的訊息暫停,要先說清楚。
@Suite("停止結果的說明")
struct StopPhaseDetailTests {
    @Test(
        "只有其他來源的「已要求停止」多一句",
        arguments: [
            (StopPhase.requested, true, "Waiting for the agent to stop."),
            (.requested, false, "Waiting for the agent to stop. Background work may stop too, and queued messages are paused."),
            (.failed, true, "Check the connection and try again."),
            (.failed, false, "Check the connection and try again."),
        ])
    func detail(_ phase: StopPhase, _ herdrPane: Bool, _ expected: String) {
        #expect(phase.detail(herdrPane: herdrPane, host: "Studio Mac") == expected)
    }
}
