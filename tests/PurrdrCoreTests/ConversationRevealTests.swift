import Foundation
import PurrdrCore
import Testing

/// 搜尋命中後捲到該則訊息(#781):訊息對應的列、捲動決策者的「捲到某列」。
@Suite("搜尋命中捲到訊息", .timeLimit(.minutes(1)))
struct ConversationRevealTests {
    private static func message(_ id: String, _ text: String, role: TranscriptMessage.Role = .assistant) -> TranscriptMessage {
        TranscriptMessage(id: id, role: role, date: nil, parts: [.text(text)])
    }

    @Test("訊息對應到自己的列:助理文字與使用者泡泡")
    func messageMapsToItsRow() {
        var timeline = ConversationTimeline()
        _ = timeline.reset([Self.message("u1", "問題", role: .user), Self.message("a1", "回答"), Self.message("a2", "再說明")])

        let assistantRow = timeline.rowID(forMessageID: "a2")
        let userRow = timeline.rowID(forMessageID: "u1")

        #expect(timeline.rows.map(\.id).contains(assistantRow ?? ""))
        #expect(timeline.rows.map(\.id).contains(userRow ?? ""))
        #expect(assistantRow != userRow)
        #expect(timeline.rows.firstIndex { $0.id == userRow } == 0)
        #expect(timeline.rows.firstIndex { $0.id == assistantRow } == 2)
    }

    @Test("沒有這則訊息:沒有列")
    func unknownMessageHasNoRow() {
        var timeline = ConversationTimeline()
        _ = timeline.reset([Self.message("a1", "回答")])

        #expect(timeline.rowID(forMessageID: "nope") == nil)
        #expect(timeline.rowID(forMessageID: "a") == nil, "前綴相同但不是同一則訊息")
    }

    @Test("捲到某列:輸出一個捲動目標、改成閱讀")
    func revealScrollsOnceAndStopsFollowing() {
        var positioning = ChatPositioning()
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.isPinnedToLatest)

        positioning.receive(.revealRow(id: "r2"))

        #expect(positioning.nextTarget(distanceFromBottom: 500) == .row(id: "r2", animated: true))
        #expect(positioning.nextTarget(distanceFromBottom: 500) == nil)
        #expect(!positioning.isPinnedToLatest)
    }

    @Test("捲到某列之後,新的回覆不把畫面拉回底部")
    func newContentDoesNotPullBack() {
        var positioning = ChatPositioning()
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        positioning.receive(.revealRow(id: "r2"))
        _ = positioning.nextTarget(distanceFromBottom: 500)

        positioning.receive(.timeline(ConversationTimeline.Update(
            cause: .agentReply, changes: [.inserted(ConversationRow(id: "r9", entry: .item(.agentText(AgentText(id: "r9", markdown: "新", date: nil)))), at: 9)])))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))

        #expect(positioning.nextTarget(distanceFromBottom: 500) == nil)
    }
}
