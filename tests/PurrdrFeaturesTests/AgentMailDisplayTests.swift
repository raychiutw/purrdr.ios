import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// Agent 訊息卡片的文字(#1727):收到、寄出、合併、沒有名稱。
@Suite("Agent 訊息卡片文字")
struct AgentMailDisplayTests {
    private static func display(_ direction: AgentMessages.Direction, _ mails: [(String?, String?, String)]) -> AgentMailDisplay {
        AgentMailDisplay(card: AgentMailCard(
            id: "a:0", direction: direction,
            entries: mails.enumerated().map { index, mail in
                AgentMailCard.Entry(id: "a:\(index)", mail: AgentMail(name: mail.0, subject: mail.1, body: mail.2), date: Date(timeIntervalSince1970: Double(index) * 60))
            }))
    }

    @Test("收到一則:寄件者、主旨、時間")
    func received() {
        let display = Self.display(.received, [("審查工人", "#560 完成", "沒有發現問題。")])

        #expect(display.title == "審查工人")
        #expect(display.summary == "#560 完成")
        #expect(display.date == Date(timeIntervalSince1970: 0))
    }

    @Test("寄出:寫交給誰")
    func sent() {
        #expect(Self.display(.sent, [("文件工人", "補說明", "")]).title == "To 文件工人")
    }

    @Test("沒有名稱寫「另一個 Agent」", arguments: [(AgentMessages.Direction.received, "Another Agent"), (.sent, "To Another Agent")])
    func unnamed(_ direction: AgentMessages.Direction, _ expected: String) {
        #expect(Self.display(direction, [(nil, "狀況", "")]).title == expected)
    }

    @Test("多則:寫出名稱與則數,時間取最新一則")
    func merged() {
        let display = Self.display(.received, [("甲", "一", ""), ("乙", "二", ""), ("甲", "三", ""), (nil, "四", "")])

        #expect(display.title == ["甲", "乙", "Another Agent"].formatted(.list(type: .and, width: .narrow)))
        #expect(display.summary == "4 messages")
        #expect(display.date == Date(timeIntervalSince1970: 180))
    }

    @Test("沒有主旨用內文第一個非空行;都沒有就不寫")
    func summaryFallback() {
        #expect(Self.display(.received, [("甲", nil, "\n第一行\n第二行")]).summary == "第一行")
        #expect(Self.display(.received, [("甲", "", "")]).summary == nil)
    }

    @Test("拷貝:主旨加內文;多則時各自帶名稱,之間空一行")
    func copyText() {
        #expect(Self.display(.received, [("甲", "完成", "已併入")]).copyText == "完成\n已併入")
        #expect(Self.display(.sent, [("甲", "一", ""), (nil, nil, "內文")]).copyText == "To 甲\n一\n\nTo Another Agent\n內文")
    }

    @Test("只知道有信、沒有主旨與內文:沒有摘要,也沒有東西可拷貝")
    func nothingToCopy() {
        let display = Self.display(.received, [(nil, nil, "")])

        #expect(display.summary == nil)
        #expect(!display.canCopy)
        #expect(Self.display(.received, [("甲", nil, "內文")]).canCopy)
    }

}
