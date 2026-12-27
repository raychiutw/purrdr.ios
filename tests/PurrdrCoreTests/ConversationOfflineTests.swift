import Foundation
import PurrdrCore
import Testing

private func text(_ id: String, _ body: String, role: TranscriptMessage.Role = .assistant) -> TranscriptMessage {
    TranscriptMessage(id: id, role: role, date: nil, parts: [.text(body)])
}

@Suite("對話內搜尋")
struct ConversationOfflineTests {
    @Test("搜尋:不分大小寫、依對話順序,附前後文片段")
    func searchFindsCaseInsensitively() throws {
        let messages = [text("a", "Fixed the Login bug"), text("b", "unrelated"), text("c", "login again?", role: .user)]

        let matches = ConversationSearch.matches(query: "LOGIN", in: messages)

        #expect(matches.map(\.messageID) == ["a", "c"])
        try #require(matches.count == 2)
        #expect(try matches.element(at: 1).role == .user)
        #expect(try matches.element(at: 0).snippet.contains("Login"))
    }

    @Test("搜尋:空白查詢沒有結果;沒有命中沒有結果")
    func searchEmptyAndMiss() {
        let messages = [text("a", "hello")]

        #expect(ConversationSearch.matches(query: "   ", in: messages).isEmpty)
        #expect(ConversationSearch.matches(query: "", in: messages).isEmpty)
        #expect(ConversationSearch.matches(query: "zzz", in: messages).isEmpty)
    }

    @Test("搜尋:一則訊息多處命中只算一筆;長訊息的片段有長度上限並含命中處")
    func searchSnippetIsBounded() throws {
        let long = String(repeating: "前文 ", count: 100) + "needle" + String(repeating: " 後文", count: 100) + " needle"

        let matches = ConversationSearch.matches(query: "needle", in: [text("a", long)])

        let only = try #require(matches.first)
        #expect(matches.count == 1)
        #expect(only.snippet.contains("needle"))
        #expect(only.snippet.count <= 120)
    }

    @Test("搜尋:也找得到系統註記,不找工具呼叫的內部欄位")
    func searchCoversNotesNotToolInternals() {
        let note = TranscriptMessage(id: "n", role: .system, date: nil, parts: [.note("compacted context")])
        let tool = TranscriptMessage(id: "t", role: .assistant, date: nil, parts: [.toolCall(id: "x", name: "Bash", input: "compacted", path: nil)])

        #expect(ConversationSearch.matches(query: "compacted", in: [note, tool]).map(\.messageID) == ["n"])
    }
}
