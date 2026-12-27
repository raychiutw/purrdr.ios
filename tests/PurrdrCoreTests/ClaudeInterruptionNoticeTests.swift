import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// #811:Claude 把中斷記成沒有任何 harness 旗標的 `user` 行;不能顯示成使用者泡泡。
@Suite("Claude 對話紀錄:中斷與系統產生的文字")
struct ClaudeInterruptionNoticeTests {
    static func userLine(_ text: String, extra: String = "") -> String {
        let quoted = String(String(data: try! JSONSerialization.data(withJSONObject: [text]), encoding: .utf8)!.dropFirst().dropLast())
        return #"{"type":"user","uuid":"u1","timestamp":"2026-12-02T05:00:00Z","message":{"role":"user","content":[{"type":"text","text":\#(quoted)}]}\#(extra)}"#
    }

    static func assistantLine(_ text: String, model: String, isApiError: Bool) -> String {
        let flag = isApiError ? #","isApiErrorMessage":true"# : ""
        return #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-02T05:00:00Z","message":{"role":"assistant","model":"\#(model)","content":[{"type":"text","text":"\#(text)"}]}\#(flag)}"#
    }

    static func interruptions(in items: [ConversationItem]) -> [InterruptionKind?] {
        items.compactMap { item in
            if case .note(let note) = item { note.interruption } else { nil }
        }
    }

    @Test("兩種中斷文字,有沒有 interruptedMessageId 都成為系統註記,不是使用者泡泡", arguments: [
        ("[Request interrupted by user]", #","interruptedMessageId":"m1""#, InterruptionKind.stopped),
        ("[Request interrupted by user]", "", .stopped),
        ("[Request interrupted by user for tool use]", #","interruptedMessageId":"m1""#, .toolNotRun),
        ("[Request interrupted by user for tool use]", "", .toolNotRun),
    ])
    func interruptionBecomesNote(text: String, extra: String, expected: InterruptionKind) {
        let messages = HostSideClaudeTranscript.messages(in: Self.userLine(text, extra: extra))
        let items = Conversation.items(from: messages)

        #expect(messages.first?.role == .system)
        #expect(items.count == 1)
        #expect(Self.interruptions(in: items) == [expected])
        #expect(!items.contains { if case .user = $0 { true } else { false } })
    }

    @Test("字串內容的中斷行也認得;前後空白不影響")
    func plainStringContent() {
        let line = #"{"type":"user","uuid":"u2","message":{"role":"user","content":"[Request interrupted by user]\n"}}"#
        #expect(Self.interruptions(in: Conversation.items(from: HostSideClaudeTranscript.messages(in: line))) == [.stopped])
    }

    @Test("使用者真的打了包含這段文字的訊息,照原樣顯示成使用者泡泡", arguments: [
        "why does it say [Request interrupted by user]?",
        "[Request interrupted by user] please continue",
        "[Request interrupted by someone]",
    ])
    func typedTextStaysUserBubble(text: String) throws {
        let items = Conversation.items(from: HostSideClaudeTranscript.messages(in: Self.userLine(text)))

        #expect(items.count == 1)
        guard case .user(let bubble) = try items.element(at: 0) else { Issue.record("應為使用者泡泡"); return }
        #expect(bubble.text == text)
    }

    @Test("中斷不產生列表預覽文字")
    func noPreview() {
        let messages = HostSideClaudeTranscript.messages(in: Self.userLine("[Request interrupted by user]"))

        #expect(Conversation.preview(of: messages) == nil)
    }

    @Test("中斷行夾在使用者訊息之間:前後的訊息保持原樣,順序不變")
    func orderIsPreserved() throws {
        let lines = [Self.userLine("do it"), Self.userLine("[Request interrupted by user]"), Self.userLine("again")]
        let items = Conversation.items(from: lines.flatMap(HostSideClaudeTranscript.messages(in:)))

        #expect(items.count == 3)
        if case .user(let first) = try items.element(at: 0), case .user(let last) = try items.element(at: 2) {
            #expect(first.text == "do it")
            #expect(last.text == "again")
        } else {
            Issue.record("前後應為使用者泡泡")
        }
        #expect(Self.interruptions(in: items) == [.stopped])
    }

    @Test("<synthetic> 的「No response requested.」不顯示成 Agent 回覆")
    func noResponseRequestedIsHidden() {
        let line = Self.assistantLine("No response requested.", model: "<synthetic>", isApiError: false)
        #expect(HostSideClaudeTranscript.messages(in: line).isEmpty)
    }

    @Test("<synthetic> 的其他文字、一般模型說同一句話,照常顯示")
    func otherSyntheticTextStays() {
        let other = Self.assistantLine("Done.", model: "<synthetic>", isApiError: false)
        let real = Self.assistantLine("No response requested.", model: "claude-opus-4-7", isApiError: false)
        #expect(HostSideClaudeTranscript.messages(in: other).count == 1)
        #expect(HostSideClaudeTranscript.messages(in: real).count == 1)
    }

    @Test("isApiErrorMessage 的訊息保留原文,但是系統註記,不是 Agent 文字")
    func apiErrorIsSystemNote() throws {
        let line = Self.assistantLine("You've hit your limit", model: "<synthetic>", isApiError: true)
        let messages = HostSideClaudeTranscript.messages(in: line)
        let items = Conversation.items(from: messages)

        #expect(messages.first?.role == .system)
        #expect(items.count == 1)
        guard case .note(let note) = try items.element(at: 0) else { Issue.record("應為系統註記"); return }
        #expect(note.text == "You've hit your limit")
        #expect(note.interruption == nil)
        #expect(Conversation.preview(of: messages) == nil)
    }
}
