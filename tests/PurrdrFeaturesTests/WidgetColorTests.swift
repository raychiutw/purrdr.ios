@testable import PurrdrDesign
@testable import PurrdrFeatures
import PurrdrNotificationContent
import Testing

/// 小工具與聊天列取色用型別化的角色與槽位:打錯名稱編不過(#1564、#1597)。
@Suite("小工具顏色角色")
struct WidgetColorTests {
    @Test("聊天列的頭像槽位一一對到色票 `avatar-N`", arguments: AgentAvatarSlot.allCases)
    func avatarSlots(slot: AgentAvatarSlot) {
        #expect(WhiteTextFill.avatar(slot: slot).token.token.rawValue == "avatar-\(slot.rawValue)")
    }

    /// 小工具 extension 不能被測試匯入:槽位對角色的窮舉 switch 由原始碼核對沒有接錯位。
    @Test("小工具的槽位對照沒有接錯")
    func widgetSlotMapping() throws {
        let file = try #require(RemainingColorTests.widgetSources().first { $0.name == "AgentWidgetViews.swift" })
        let tokens = file.tokens.map(\.text).joined()
        for slot in AgentAvatarSlot.allCases {
            #expect(tokens.contains("case.slot\(slot.rawValue):.avatar\(slot.rawValue)"), "slot\(slot.rawValue)")
        }
    }
}
