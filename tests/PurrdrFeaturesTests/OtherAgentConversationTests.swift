import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Grok、Antigravity、Pi／OMP 的對話閱讀與列表預覽(行為規格 §4.3–4.5)。【未實測】對話紀錄是依文件撰寫的 fixture;
/// herdr 走假主機(以錄製的 snapshot 為底，把 `w1:p6` 改成其他 agent),對話紀錄腳本在本機對真實檔案執行。
@MainActor
@Suite("對話閱讀：其他 agent")
struct OtherAgentConversationTests {
    static let bridge = HerdrCommand.bridge()
    static let paneID = ConversationModelTests.paneID
    static let grokID = "0000a0c0-0000-4000-8000-000000000001"
    static let piID = "0000b0b0-0000-4000-8000-000000000001"

    /// 把 `w1:p6` 改成 `kind` 種類的 agent,session 參照為 `session`(snapshot 的 `agent_session`)。
    static func snapshot(kind: String, session: [String: String]) -> FakeReply {
        .recorded("session.snapshot.ndjson") {
            SnapshotEdit.agent(paneID, in: &$0) {
                $0["agent"] = kind
                $0["agent_session"] = ["source": "herdr:\(kind)", "agent": kind].merging(session) { $1 }
            }
        }
    }

    /// 符合 session 的檔案不只一個:不開任何檔、不依新舊猜，顯示非干擾式標示。
    @Test("Grok:同名 session 資料夾不只一個時不猜，顯示有歧義的標示")
    func ambiguousTranscriptIsNotGuessed() async throws {
        let setup = try ConversationModelTests.setup(transcript: nil, knownSessionID: Self.grokID)
        let data = Fixtures.otherAgentTranscript("grok/updates.jsonl")
        try setup.shell.write(data, to: ".grok/sessions/a/\(Self.grokID)/updates.jsonl")
        try setup.shell.write(data, to: ".grok/sessions/b/\(Self.grokID)/updates.jsonl")
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(kind: "grok", session: ["kind": "id", "value": Self.grokID]))

        await setup.model.poll()

        #expect(setup.model.phase == .ready)
        #expect(setup.model.banner == .ambiguous)
        #expect(setup.model.items.isEmpty)
        #expect(await setup.host.shellCommands.count == 1)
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
