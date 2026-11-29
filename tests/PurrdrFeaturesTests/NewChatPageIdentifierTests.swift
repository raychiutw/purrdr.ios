import Foundation
import Testing

/// 新增聊天的 `newChat.page` identifier 必須在 `appGroupedList()` 之前(#683 之後 `appGroupedList` 會疊頂端淡模糊,
/// 疊在 identifier 之後就繼承它,UI 測試 `swipeUp` 抓到 54pt 高的那條、表單捲不動,`newChat.folder` 找不到)。
@Suite("新增聊天頁面 identifier")
struct NewChatPageIdentifierTests {
    @Test("newChat.page 在 appGroupedList 之前")
    func identifierComesBeforeGroupedList() throws {
        let view = try SourceScan.file("NewChatView.swift")
        let identifier = try #require(view.matches(#".accessibilityIdentifier("newChat.page")"#).first)
        let list = try #require(view.matches(".appGroupedList()").first)
        #expect(identifier.range.lowerBound < list.range.lowerBound, "identifier 要在 appGroupedList() 之前,否則頂端淡模糊會繼承它")
    }
}
