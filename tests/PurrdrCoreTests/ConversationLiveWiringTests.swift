import Foundation
import PurrdrCore
import Testing

/// 串流接進聊天的純邏輯(#762b):長對話只留最後幾則、時間軸怎麼套用更新、更正沿用列身分。
@Suite("聊天串流接線", .timeLimit(.minutes(1)))
struct ConversationLiveWiringTests {
    private static func message(_ id: String, _ text: String, role: TranscriptMessage.Role = .assistant) -> TranscriptMessage {
        TranscriptMessage(id: id, role: role, date: nil, parts: [.text(text)])
    }

    private static func update(_ before: [TranscriptMessage], _ after: [TranscriptMessage]) throws -> ConversationLiveUpdate {
        var rows = ConversationLiveRows()
        _ = rows.apply(try replica(before))
        let applied = rows.apply(try replica(after))
        return try #require(applied)
    }

    private static func replica(_ messages: [TranscriptMessage]) throws -> ConversationReplica {
        let entries = try messages.enumerated().map { index, message -> String in
            let json = String(decoding: try JSONEncoder().encode(message.parts.compactMap { part -> String? in
                if case .text(let text) = part { return text } else { return nil }
            }.first ?? ""), as: UTF8.self)
            let body = "{\"id\":\"\(message.id)\",\"role\":\"\(message.role.rawValue)\",\"parts\":[{\"type\":\"text\",\"text\":\(json)}]}"
            let quoted = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
            return "{\"id\":\"\(message.id)\",\"seq\":\(index + 1),\"message\":\(quoted)}"
        }
        let text = "{\"hostId\":\"H\",\"journalId\":\"J\",\"lastSeq\":\(messages.count),\"entries\":[\(entries.joined(separator: ","))]}"
        return try JSONDecoder().decode(ConversationReplica.self, from: Data(text.utf8))
    }

    @Test("只留最後 limit 則;超過的最舊訊息不成為列")
    func limitKeepsNewestMessages() throws {
        var rows = ConversationLiveRows(limit: 2)

        let applied = rows.apply(try Self.replica([Self.message("a", "A"), Self.message("b", "B"), Self.message("c", "C")]))
        let update = try #require(applied)

        #expect(update.messages.map(\.id) == ["b", "c"])
    }

    @Test("第一次:整份換上(時間軸上是別的來源的內容)")
    func initialReplacesAll() throws {
        let update = try Self.update([], [Self.message("a", "A")])

        #expect(update.timelineInput(isInitial: true) == .replaceAll(update.messages))
    }

    @Test("尾端新增:只接在後面")
    func tailInsertAppends() throws {
        let before = [Self.message("a", "A")]
        let update = try Self.update(before, before + [Self.message("b", "B")])

        #expect(update.timelineInput(isInitial: false) == .append([Self.message("b", "B")]))
    }

    @Test("更正:整份換上")
    func correctionReplacesAll() throws {
        let update = try Self.update([Self.message("a", "A"), Self.message("b", "你")], [Self.message("a", "A"), Self.message("b", "你好")])

        #expect(update.timelineInput(isInitial: false) == .replaceAll(update.messages))
    }

    @Test("同時更正又新增:整份換上")
    func correctionPlusInsertReplacesAll() throws {
        let update = try Self.update([Self.message("a", "A")], [Self.message("a", "A 完整"), Self.message("b", "B")])

        #expect(update.timelineInput(isInitial: false) == .replaceAll(update.messages))
    }

    @Test("最舊的被修剪:整份換上")
    func trimReplacesAll() throws {
        var rows = ConversationLiveRows(limit: 2)
        _ = rows.apply(try Self.replica([Self.message("a", "A"), Self.message("b", "B")]))

        let applied = rows.apply(try Self.replica([Self.message("a", "A"), Self.message("b", "B"), Self.message("c", "C")]))
        let update = try #require(applied)

        #expect(update.timelineInput(isInitial: false) == .replaceAll([Self.message("b", "B"), Self.message("c", "C")]))
    }

    @Test("時間軸 replaceAll:串流中的更正原地更新同一列,不新增不刪除,原因是新內容")
    func timelineReplaceAllUpdatesInPlace() {
        var timeline = ConversationTimeline()
        _ = timeline.append([Self.message("a", "A", role: .user), Self.message("b", "你")])
        let rowIDsBefore = timeline.rows.map(\.id)

        let update = timeline.replaceAll([Self.message("a", "A", role: .user), Self.message("b", "你好,世界")])

        #expect(timeline.rows.map(\.id) == rowIDsBefore)
        #expect(update.cause == .agentReply)
        #expect(update.changes.count == 1)
        if case .updated(let row, _)? = update.changes.first {
            #expect(row.id == rowIDsBefore.last)
        } else {
            Issue.record("不是原地更新:\(update.changes)")
        }
    }

    @Test("時間軸 replaceAll:同 id 只有一列")
    func timelineReplaceAllDeduplicates() {
        var timeline = ConversationTimeline()

        _ = timeline.replaceAll([Self.message("a", "A"), Self.message("a", "A 重複")])

        #expect(timeline.rows.count == 1)
    }
}
