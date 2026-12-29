import Foundation
import PurrdrCore
import Testing

/// Agent 之間的訊息與「沒有要回報的事」(#1727):只讀主機給的片段。
@Suite("Agent 訊息")
struct AgentMailTests {
    private static func mail(
        _ id: String, _ direction: AgentMessages.Direction = .received, _ items: [AgentMail] = [AgentMail(name: "審查工人", subject: "完成", body: "已併入")],
        date: Date? = nil
    ) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .system, date: date, parts: [.agentMessages(AgentMessages(direction: direction, items: items))])
    }

    private static func quiet(_ id: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: nil, parts: [.quiet])
    }

    private static func user(_ id: String, _ text: String = "請審查") -> TranscriptMessage {
        TranscriptMessage(id: id, role: .user, date: nil, parts: [.text(text)])
    }

    private static func reply(_ id: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: nil, parts: [.text("好")])
    }

    private static func tool(_ id: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: nil, parts: [.toolCall(id: id, name: "Bash", input: "ls", path: nil)])
    }

    private static func thinking(_ id: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: nil, parts: [.thinking("想")])
    }

    private static func cards(_ items: [ConversationItem]) -> [AgentMailCard] {
        items.compactMap { if case .agentMail(let card) = $0 { card } else { nil } }
    }

    private static func quietCount(_ items: [ConversationItem]) -> Int {
        items.count { if case .quiet = $0 { true } else { false } }
    }

    @Test("共用案例:每則帶 agentMessages／quiet 的訊息解得出對應片段")
    func sharedCases() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../vendor/purrdr-host/protocol/agent-message-cases.json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var mails = 0
        var quiets = 0
        for testCase in try #require(object["cases"] as? [[String: Any]]) {
            for expected in try #require(testCase["messages"] as? [[Any]]) {
                let role = try #require(expected.first as? String)
                let parts = try #require(expected.last as? [[String: Any]])
                let data = try JSONSerialization.data(withJSONObject: ["id": "m", "role": role, "parts": parts])
                let message = try #require(JournalMessageDecoder.decode(String(decoding: data, as: UTF8.self)))
                for (part, wire) in zip(message.parts, parts) {
                    switch wire["type"] as? String {
                    case "agentMessages":
                        guard case .agentMessages(let messages) = part else { Issue.record("\(testCase["name"] ?? "")"); continue }
                        mails += 1
                        #expect(messages.direction.rawValue == wire["direction"] as? String)
                        let items = try #require(wire["items"] as? [[String: Any]])
                        #expect(messages.items == items.map {
                            AgentMail(name: $0["name"] as? String, subject: $0["subject"] as? String, body: $0["body"] as? String ?? "")
                        })
                    case "quiet":
                        quiets += 1
                        #expect(part == .quiet)
                    default:
                        break
                    }
                }
            }
        }
        #expect(mails == 14)
        #expect(quiets == 3)
    }

    @Test("看不懂的方向或沒有內容:保留原文成註記")
    func unknownShapeStaysNote() throws {
        for part in [#"{"type":"agentMessages","direction":"forwarded","items":[{"body":"x"}]}"#, #"{"type":"agentMessages","direction":"received","items":[]}"#] {
            let message = try #require(JournalMessageDecoder.decode(#"{"id":"m","role":"system","parts":[\#(part)]}"#))
            guard case .note = message.parts.first else { Issue.record("\(part)"); continue }
        }
    }

    @Test("空的寄件者名稱解碼成沒有名稱")
    func emptyNameIsNil() throws {
        let part = #"{"type":"agentMessages","direction":"received","items":[{"name":"","body":"x"}]}"#
        let message = try #require(JournalMessageDecoder.decode(#"{"id":"m","role":"system","parts":[\#(part)]}"#))

        #expect(message.parts == [.agentMessages(AgentMessages(direction: .received, items: [AgentMail(name: nil, subject: nil, body: "x")]))])
    }

    @Test("編碼與解碼來回一致(Demo 主機與快取用)")
    func roundTrips() throws {
        for message in [Self.mail("a", .sent, [AgentMail(name: nil, subject: nil, body: "內文")]), Self.quiet("b")] {
            #expect(JournalMessageDecoder.decode(ConversationMessageEncoder.encode(message)) == message)
            #expect(try JSONDecoder().decode(TranscriptMessage.self, from: JSONEncoder().encode(message)) == message)
        }
    }

    @Test("收到一則:一張卡,帶名稱、主旨、時間")
    func receivedOne() {
        let date = Date(timeIntervalSince1970: 1_000)
        let cards = Self.cards(Conversation.items(from: [Self.mail("a", date: date)]))

        #expect(cards.map(\.direction) == [.received])
        #expect(cards.first?.entries.map(\.mail) == [AgentMail(name: "審查工人", subject: "完成", body: "已併入")])
        #expect(cards.first?.entries.first?.date == date)
    }

    @Test("連續多則收成一張;同一則訊息裡的多封也是;列身分是第一封")
    func consecutiveMerge() {
        let two = [AgentMail(name: "甲", subject: nil, body: "1"), AgentMail(name: "乙", subject: nil, body: "2")]
        let cards = Self.cards(Conversation.items(from: [Self.mail("a", .received, two), Self.mail("b")]))

        #expect(cards.count == 1)
        #expect(cards.first?.entries.count == 3)
        #expect(cards.first?.id == "a:0")
        #expect(cards.first?.names == ["甲", "乙", "審查工人"])
    }

    @Test("寄出與收到不併;工具步驟、使用者的話、Agent 回覆夾在中間不併", arguments: [
        [mail("a"), mail("b", .sent)],
        [mail("a"), tool("t"), mail("b")],
        [mail("a"), user("u"), mail("b")],
        [mail("a"), reply("r"), mail("b")],
        [mail("a"), quiet("q"), mail("b")],
    ])
    func interruptedDoesNotMerge(_ messages: [TranscriptMessage]) {
        #expect(Self.cards(Conversation.items(from: messages)).count == 2)
    }

    @Test("「沒有要回報的事」:那一輪什麼都沒做才顯示(思考不算做事)", arguments: [
        ([mail("a"), quiet("q")], 1),
        ([user("u"), thinking("t"), quiet("q")], 1),
        ([quiet("q")], 1),
        ([mail("a"), tool("t"), quiet("q")], 0),
        ([user("u"), reply("r"), quiet("q")], 0),
        ([mail("a"), mail("s", .sent), quiet("q")], 0),
        ([user("u"), tool("t"), quiet("q"), mail("a"), quiet("q2")], 1),
        // 先說沒事、同一輪後來又做事:淡色行收掉。
        ([mail("a"), quiet("q"), tool("t")], 0),
        ([user("u"), quiet("q"), reply("r")], 0),
        ([quiet("q"), mail("s", .sent)], 0),
        ([user("u"), quiet("q"), user("u2"), tool("t")], 1),
    ])
    func quietVisibility(_ messages: [TranscriptMessage], _ expected: Int) {
        #expect(Self.quietCount(Conversation.items(from: messages)) == expected)
    }

    @Test("串流增量接在同一張卡:列身分不變、只原地更新")
    func appendingKeepsRowID() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.mail("a")])
        let update = timeline.append([Self.mail("b")])

        #expect(timeline.rows.map(\.id) == ["a:0"])
        #expect(Self.cards(timeline.items).first?.entries.count == 2)
        guard case .updated(let row, at: 0) = update.changes.first, update.changes.count == 1 else {
            Issue.record("\(update.changes)")
            return
        }
        #expect(row.id == "a:0")
    }

    @Test("往前翻頁跨頁接起來:併成一張,畫面上那一列的身分不變,結果等於整份重建")
    func prependAcrossPageMerges() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.mail("b"), Self.reply("r")])
        let update = timeline.prependOlder([Self.user("u"), Self.mail("a")])

        #expect(timeline.rows.map(\.id) == ["u", "b:0", "r:0"])
        #expect(Self.cards(timeline.items).first?.entries.map(\.id) == ["a:0", "b:0"])
        #expect(!update.changes.contains { if case .removed(let id) = $0 { id == "b:0" } else { false } })
    }

    @Test("往前翻頁補到這一輪做過事:原本顯示的淡色一行收掉")
    func prependRevealsTurnDidWork() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.quiet("q")])
        #expect(Self.quietCount(timeline.items) == 1)

        _ = timeline.prependOlder([Self.user("u"), Self.tool("t")])

        #expect(Self.quietCount(timeline.items) == 0)
        #expect(timeline.items == Conversation.items(from: [Self.user("u"), Self.tool("t"), Self.quiet("q")]))
    }

    @Test("淡色行顯示後同一輪又做事(串流):收掉,結果等於整份重建")
    func streamedWorkRemovesQuietLine() {
        let messages = [Self.user("u"), Self.quiet("q"), Self.tool("t")]
        var timeline = ConversationTimeline()
        _ = timeline.append(Array(messages.prefix(2)))
        #expect(Self.quietCount(timeline.items) == 1)

        _ = timeline.append(Array(messages.suffix(1)))

        #expect(Self.quietCount(timeline.items) == 0)
        #expect(timeline.items == Conversation.items(from: messages))
        #expect(timeline.rows.map(\.id) == timeline.items.map(\.id))
    }

    @Test("舊頁尾端是淡色行、接著的這頁同一輪做了事:往前翻頁後收掉")
    func prependOlderQuietBeforeWork() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.tool("t")])

        _ = timeline.prependOlder([Self.user("u"), Self.quiet("q")])

        #expect(Self.quietCount(timeline.items) == 0)
        #expect(timeline.items == Conversation.items(from: [Self.user("u"), Self.quiet("q"), Self.tool("t")]))
    }

    @Test("往前翻頁後接著串流:這一輪做過事的狀態延續")
    func turnStateSurvivesPrepend() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.thinking("t2")])
        _ = timeline.prependOlder([Self.user("u"), Self.tool("t")])
        _ = timeline.append([Self.quiet("q")])

        #expect(Self.quietCount(timeline.items) == 0)
    }

    @Test("捨棄最舊訊息:卡片沿用身分")
    func dropOldestKeepsRowID() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.mail("a"), Self.mail("b")])
        _ = timeline.dropOldest(messageCount: 1)

        #expect(timeline.rows.map(\.id) == ["a:0"])
    }

    @Test("不把它當成使用者的話:沒有泡泡、列表預覽略過、安靜的一行也不進預覽")
    func notTheUsersWords() {
        let messages = [Self.user("u", "開始"), Self.mail("a"), Self.quiet("q")]

        #expect(Conversation.items(from: messages).count { if case .user = $0 { true } else { false } } == 1)
        #expect(Conversation.preview(of: messages)?.text == "開始")
    }

    @Test("搜尋找得到名稱、主旨、內文,角色是 system;命中後面那封也捲得到同一張卡")
    func search() {
        let messages = [Self.mail("a"), Self.mail("b", .received, [AgentMail(name: "文件工人", subject: "草稿", body: "第二封內文")])]
        for query in ["文件工人", "草稿", "第二封"] {
            #expect(ConversationSearch.matches(query: query, in: messages).map(\.role) == [.system])
        }
        var timeline = ConversationTimeline()
        _ = timeline.append(messages)

        #expect(timeline.rowID(forMessageID: "b") == "a:0")
    }

    @Test("收到訊息之後的第一則回覆是新的一輪(帶頭像與名稱)")
    func mailStartsTurn() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.user("u"), Self.reply("r1"), Self.mail("a"), Self.reply("r2")])

        #expect(ConversationEntry.turnStartTextIDs(in: timeline.rows.map(\.entry)) == ["r1:0", "r2:0"])
    }
}
