import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 停止其他來源對話(#1605):只由主機停,app 沒有 herdr Pane,永遠不送按鍵。
@Suite("其他來源對話:停止")
struct AgentSourceStopTests {
    private static let paneID = "n:chat-1"

    private static func host(_ report: AgentStopReport? = nil, failure: (any Error & Sendable)? = nil) async -> FakeHostConnection {
        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures([.agentStop])
        if let report { await connection.stub(.agentStop, report) }
        if let failure { await connection.stub(.agentStop, failure: failure) }
        return connection
    }

    private static func stop(_ connection: FakeHostConnection) async -> StopOutcome {
        await PromptDelivery(client: HerdrClient(connection: connection)).stop(paneID: paneID, session: "s1", allowsKeyFallback: false)
    }

    private static func keys(_ connection: FakeHostConnection) async -> [String] {
        await connection.requests.filter { $0.contains("send_keys") }
    }

    @Test(
        "主機的每種結果:收下是「已要求停止」,證明不了是「無法確認」,做不到是「沒有停任何東西」",
        arguments: [
            (AgentStopReport.Outcome.stopped, StopOutcome.stopped(.idle)),
            (.accepted, .requested),
            (.notStopped, .unconfirmed),
            (.blocked, .needsAnswer),
            (.unreadable, .unreadable),
            (.unsupported, .refused),
        ])
    func outcomes(wire: AgentStopReport.Outcome, expected: StopOutcome) async {
        let connection = await Self.host(AgentStopReport(outcome: wire))

        #expect(await Self.stop(connection) == expected)
        #expect(await Self.keys(connection).isEmpty)
    }

    @Test(
        "主機明確沒做:沒有停任何東西,不退回送 Esc",
        arguments: [
            HerdrError.herdr(code: "agent_action_refused", message: "no"),
            HerdrError.herdr(code: "agent_action_unsupported", message: "no"),
        ])
    func refused(error: HerdrError) async {
        let connection = await Self.host(failure: error)

        #expect(await Self.stop(connection) == .refused)
        #expect(await Self.keys(connection).isEmpty)
    }

    @Test("來源現在不能用、主機服務太舊:沒有停任何東西")
    func unavailable() async {
        let down = await Self.host(failure: HostServiceError.agentSourceUnavailable(message: "no"))
        #expect(await Self.stop(down) == .refused)

        let old = await Self.host()
        await old.setAdvertisedFeatures([])
        #expect(await Self.stop(old) == .refused)
        #expect(await Self.keys(old).isEmpty)
    }

    @Test("wire 的 accepted 不當成沒停")
    func wireAccepted() {
        #expect(AgentStopReport(.init(requestId: "1", target: .turn, outcome: .accepted)).outcome == .accepted)
    }
}
