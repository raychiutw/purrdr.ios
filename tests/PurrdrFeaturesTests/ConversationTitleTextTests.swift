import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 聊天的標題文字(#476、#739):畫面頂端不顯示,只給 VoiceOver 與 iPad 視窗標題;內容由 model 產生。
@MainActor
@Suite("聊天標題文字")
struct ConversationTitleTextTests {
    @Test("名稱是 Tab 名稱;沒有 Tab 名稱(還沒讀到 snapshot)退回 Workspace 名稱")
    func capsuleName() {
        #expect(ConversationHeader(title: "ledger", status: .online, segments: [], tabName: "整理帳本").capsuleName == "整理帳本")
        #expect(ConversationHeader(title: "ledger", status: .online, segments: []).capsuleName == "ledger")
        #expect(ConversationHeader(title: "ledger", status: .online, segments: [], tabName: "").capsuleName == "ledger")
    }

    @Test("poll 後標題帶 snapshot 的 Tab 名稱:預設數字名稱是「Tab N」(N 是在 workspace 裡的順序)")
    func modelHeaderCarriesTabName() async throws {
        let setup = try ConversationHeaderTests.setup()
        await setup.host.bridge.expect(ConversationHeaderTests.bridge, reply: ConversationHeaderTests.snapshot(status: "idle"))
        await setup.model.poll()
        #expect(setup.model.header.tabName == "Tab 1")
        #expect(setup.model.header.capsuleName == "Tab 1")
    }
}
