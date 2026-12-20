import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 回答當下對話最底是還沒被紀錄確認的送出回音(使用者在核准卡等待時又送了一則訊息)時,
/// 回音的錨點不能綁在那則本機回音上:回音確認後 id 會換成紀錄的使用者訊息,位置也一直在最底。
@Suite("回答回音的錨點:回答時最底是待確認的送出回音")
struct AnswerEchoAnchorTests {
    static let base = Date(timeIntervalSince1970: 1_000)

    static func user(_ id: String, _ text: String, at offset: TimeInterval) -> ConversationEntry {
        .item(.user(UserBubble(id: id, text: text, date: base.addingTimeInterval(offset), imageCount: 0)))
    }

    static func agent(_ id: String, at offset: TimeInterval?) -> ConversationEntry {
        .item(.agentText(AgentText(id: id, markdown: id, date: offset.map { base.addingTimeInterval($0) })))
    }

    static let pending = PromptEcho(
        id: "p1", text: "中文", date: base.addingTimeInterval(10), state: .sent, knownUserIDs: ["u1"])

    static func echo(answeredAt entries: [ConversationEntry]) -> AnswerEcho {
        AnswerEcho(prompt: AnsweredPrompt(question: "Bash", choice: "Allowed once"), anchor: .current(in: entries))
    }

    @Test("待確認的送出回音被紀錄確認、Agent 也往下走了:回音收起")
    func settlesAfterPendingPromptIsConfirmed() throws {
        let atAnswer = [Self.user("u1", "幫我部署", at: 0), Self.agent("a1", at: 5), ConversationEntry.echo(Self.pending)]
        let echo = Self.echo(answeredAt: atAnswer)

        let later = [Self.user("u1", "幫我部署", at: 0), Self.agent("a1", at: 5), Self.user("u2", "中文", at: 10), Self.agent("a2", at: 20)]
        let evidence = try #require(echo.evidence(in: later), "錨點不能因為本機回音被確認就遺失")
        #expect(echo.isSettled(by: evidence))
    }

    @Test("送出回音還沒確認,但 Agent 已寫出新的紀錄:回音收起")
    func settlesWhenAgentContinuesBeforeConfirmation() throws {
        let atAnswer = [Self.user("u1", "幫我部署", at: 0), Self.agent("a1", at: 5), ConversationEntry.echo(Self.pending)]
        let echo = Self.echo(answeredAt: atAnswer)

        // 沒有時間的新紀錄沿用前一個時間,排在待確認的回音前面。
        let later = [Self.user("u1", "幫我部署", at: 0), Self.agent("a1", at: 5), Self.agent("a2", at: nil), ConversationEntry.echo(Self.pending)]
        let evidence = try #require(echo.evidence(in: later))
        #expect(echo.isSettled(by: evidence))
    }

    @Test("回答前就在等的送出回音本身不算新的一輪:沒有新紀錄時回音保留")
    func pendingPromptAloneDoesNotSettle() throws {
        let atAnswer = [Self.user("u1", "幫我部署", at: 0), Self.agent("a1", at: 5), ConversationEntry.echo(Self.pending)]
        let echo = Self.echo(answeredAt: atAnswer)
        let evidence = try #require(echo.evidence(in: atAnswer))
        #expect(!echo.isSettled(by: evidence))
    }
}
