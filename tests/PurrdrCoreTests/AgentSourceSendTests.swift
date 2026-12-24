import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 對其他來源的對話送訊息(#1605):主機以 `outcome` 說有沒有送到,app 照實說,無法證明時不自動重送。
@Suite("其他來源對話:送訊息")
struct AgentSourceSendTests {
    private static let chat = Agent(
        paneID: "n:chat-1", workspaceID: nil, kind: "claude", status: .idle, session: nil,
        source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read, .send]))

    private static func send(_ text: String, reply: @escaping @Sendable (String) -> HostServiceProtocol.ServerMessage) async -> (PromptOutcome, Int) {
        let service = InMemoryHostService { message in
            guard case .agentPrompt(let request) = message else { return [] }
            return [reply(request.requestId)]
        }
        let connection = HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
        let outcome = await PromptDelivery(client: HerdrClient(connection: connection))
            .send(text, to: chat, submission: PromptSubmission(idempotencyKey: "k1"))
        await connection.disconnect()
        return (outcome, service.requests(of: "agent.prompt").count)
    }

    @Test(
        "主機的每種結果:證實與收下算送到,無法證明或看不懂是「無法確認」,而且只送一次",
        arguments: [
            (HostServiceProtocol.AgentActionOutcome.confirmed, PromptOutcome.delivered),
            (.accepted, .delivered),
            (.unproven, .unconfirmed(.unproven)),
            (.unrecognized, .unconfirmed(.unproven)),
        ])
    func outcomes(wire: HostServiceProtocol.AgentActionOutcome, expected: PromptOutcome) async {
        let (outcome, sent) = await Self.send("hi") { .agentPromptResult(.init(requestId: $0, outcome: wire)) }
        #expect(outcome == expected)
        #expect(sent == 1)
    }

    @Test("斜線指令同一套規則:無法證明不當成送出")
    func slashUnproven() async {
        let (outcome, _) = await Self.send("/compact") { .agentPromptResult(.init(requestId: $0, outcome: .unproven)) }
        #expect(outcome == .unconfirmed(.unproven))
    }

    @Test(
        "主機明確沒做:說沒送出,不顯示主機原文",
        arguments: [HostServiceProtocol.ErrorCode.agentActionRefused, .agentActionUnsupported])
    func refused(code: HostServiceProtocol.ErrorCode) async {
        let (outcome, sent) = await Self.send("hi") { .errorMessage(.init(requestId: $0, code: code, message: "raw reason")) }
        #expect(outcome == .actionRefused)
        #expect(sent == 1)
    }
}
