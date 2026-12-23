@testable import PurrdrDesign
@testable import PurrdrFeatures
import PurrdrNotificationContent
import Testing

/// 小工具與聊天列取色用型別化的角色與槽位:打錯名稱編不過(#1564)。
@Suite("小工具顏色角色")
struct WidgetColorTests {
    @Test("聊天列的頭像槽位一一對到色票 `avatar-N`", arguments: AgentAvatarSlot.allCases)
    func avatarSlots(slot: AgentAvatarSlot) {
        #expect(WhiteTextFill.avatar(slot: slot).token.rawValue == "avatar-\(slot.rawValue)")
    }

    @Test("小工具的角色各對一筆 token,頭像六色齊全")
    func widgetRoles() {
        let tokens = WidgetColor.allCases.map(\.token.rawValue)
        #expect(Set(tokens).count == tokens.count)
        #expect(tokens.filter { $0.hasPrefix("avatar-") && $0 != "avatar-dot-ring" } == AgentAvatarSlot.allCases.map { "avatar-\($0.rawValue)" })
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
