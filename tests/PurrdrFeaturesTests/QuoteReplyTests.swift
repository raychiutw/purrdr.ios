import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 引用回覆(#894,spec #888 A8):長按 Agent 訊息「引用」,內容以 `>` 引用格式放進輸入列,使用者在下面接著打字再送出。
@MainActor
@Suite("引用回覆")
struct QuoteReplyTests {
    @Test("多行引用:每一行加 `> `,空行是 `>`,頭尾空白行與行尾空白去掉")
    func multilineFormat() {
        let quoted = QuoteReply.quote("\nFirst line\n\nThird line  \n- item\n\n")
        #expect(quoted == "> First line\n>\n> Third line\n> - item")
    }

    @Test("原文本身已是引用:再包一層")
    func nestedQuote() {
        #expect(QuoteReply.quote("> older") == "> > older")
    }

    @Test("只有空白:不引用")
    func blankIsNil() {
        #expect(QuoteReply.quote(" \n\t\n") == nil)
    }

    static func opened() -> (FakeHostConnection, ConversationModel) {
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: "w1:p6",
            knownSessionID: ConversationSendExpectationTests.session, cache: InMemoryConversationCache(),
            clock: ConversationClock(now: { Date(timeIntervalSince1970: 1_794_614_400) }))
        return (connection, model)
    }

    @Test("輸入列是空的:引用放進去,後面留一個空行給使用者打字")
    func quoteIntoEmptyDraft() {
        let (_, model) = Self.opened()
        model.quote("Line A\nLine B")
        #expect(model.draft == "> Line A\n> Line B\n\n")
    }

    @Test("輸入列已有文字:接在後面,中間隔一個空行")
    func quoteAfterExistingDraft() {
        let (_, model) = Self.opened()
        model.draft = "先看這個"
        model.quote("Line A")
        #expect(model.draft == "先看這個\n\n> Line A\n\n")
    }

    @Test("空白內容:輸入列不變")
    func blankQuoteKeepsDraft() {
        let (_, model) = Self.opened()
        model.draft = "原文"
        model.quote("  \n ")
        #expect(model.draft == "原文")
    }

    @Test("送出:主機收到 `>` 引用加使用者接著打的文字")
    func sentTextIsQuotePlusReply() async throws {
        let (connection, model) = Self.opened()
        await connection.setChecksSendExpectations(true)
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await connection.stub(.agentPrompt)
        model.quote("Line A\nLine B")
        model.draft += "請改成第二種做法"

        await model.send()

        let sent = try await ConversationSendExpectationTests.params(of: "agent.prompt", in: connection)
        #expect(sent["text"] as? String == "> Line A\n> Line B\n\n請改成第二種做法")
    }
}
