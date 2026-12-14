import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Antigravity 的對話閱讀與列表預覽(行為規格 §4.4);
/// herdr 走假主機(以錄製的 snapshot 為底，把 `w1:p6` 改成其他 agent),對話紀錄腳本在本機對真實檔案執行。
@MainActor
@Suite("對話閱讀：其他 agent")
struct OtherAgentConversationTests {
    static let bridge = HerdrCommand.bridge()
    static let paneID = ConversationModelTests.paneID

    /// 把 `w1:p6` 改成 `kind` 種類的 agent,session 參照為 `session`(snapshot 的 `agent_session`)。
    static func snapshot(kind: String, session: [String: String]) -> FakeReply {
        .recorded("session.snapshot.ndjson") {
            SnapshotEdit.agent(paneID, in: &$0) {
                $0["agent"] = kind
                $0["agent_session"] = ["source": "herdr:\(kind)", "agent": kind].merging(session) { $1 }
            }
        }
    }

    @Test("Antigravity:session id 還沒回報時等待(第一個 prompt 送出後才回報)")
    func antigravityWaitsForSession() async throws {
        let setup = try ConversationModelTests.setup(transcript: nil, knownSessionID: nil)
        await setup.host.bridge.expect(Self.bridge, reply: .recorded("session.snapshot.ndjson") {
            SnapshotEdit.agent(Self.paneID, in: &$0) {
                $0["agent"] = "agy"
                $0.removeValue(forKey: "agent_session")
            }
        })

        await setup.model.poll()

        #expect(setup.model.phase == .waitingForSession)
        #expect(await setup.host.shellCommands.isEmpty)
    }

}
