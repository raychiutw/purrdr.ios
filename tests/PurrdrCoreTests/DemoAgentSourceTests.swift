import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機的其他來源對話(#1601):開了才有,列表讀得到、用參照打得開。
@Suite("Demo 主機:其他對話來源")
struct DemoAgentSourceTests {
    @Test("預設沒有 Orca 對話,開了才多一段,並能用主機給的參照讀", arguments: [false, true])
    func orcaChat(_ included: Bool) async throws {
        let connection = HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(includesAgentSources: included)), deviceToken: { "demo-device-token" })
        let snapshot = try await connection.readSnapshot()
        let chat = snapshot.agents.first { $0.source != nil }

        #expect((chat != nil) == included)
        guard let chat else { return }
        #expect(chat.source?.name == "Orca")
        #expect(chat.workspaceID == nil)
        let reference = try #require(chat.conversationReference)
        let stream = try await connection.openConversation(.hostReference(reference), limit: 40, maxBytes: nil, cursor: nil)
        #expect(stream.page.messages.count == 2)
        await connection.closeConversation(streamID: stream.streamID)
        await connection.disconnect()
    }
}
