import Foundation
import Testing

/// 頁面不留小標題(#739,spec #739):小標題只在共用設定 `PageTitle.swift` 決定。
/// 每個設了 `.navigationTitle(` 的頁面,若不是 `.inline`(標題一直在頂端、不是收合出來的),就要套 `hidesCollapsedTitle()`;
/// 聊天畫面套 `hidesNavigationTitle()`。新增頁面沒套統一設定會紅。
@Suite("頁面不留小標題用法")
struct PageTitleUsageTests {
    static let sharedFile = "PageTitle.swift"
    /// 看 `.navigationTitle(` 之後多少個 token 內有沒有套用(同一個修飾鏈);遇到下一個 `navigationTitle` 就截斷。
    static let chainLength = 60

    /// 每個 `.navigationTitle(` 之後的修飾鏈片段(截到下一個 `navigationTitle`)。
    static func chains(in file: SourceFile) -> [(line: Int, tokens: [SourceToken])] {
        let titles = file.matches(".navigationTitle(")
        return titles.enumerated().map { offset, match in
            let start = match.range.lowerBound
            var end = min(file.tokens.count, start + chainLength)
            if offset + 1 < titles.count { end = min(end, titles[offset + 1].range.lowerBound) }
            return (match.line, Array(file.tokens[start ..< end]))
        }
    }

    static func chainContains(_ chain: [SourceToken], _ pattern: String) -> Bool {
        SourceSlice(file: "chain", tokens: chain).contains(pattern)
    }

    static func isCovered(_ chain: [SourceToken]) -> Bool {
        chainContains(chain, ".navigationBarTitleDisplayMode(.inline)")
            || chainContains(chain, ".hidesCollapsedTitle(")
            || chainContains(chain, ".hidesNavigationTitle()")
    }

    @Test("每個 navigationTitle 不是 inline,就套用共用的小標題設定")
    func everyTitledPageIsCovered() {
        for file in SourceScan.files(.features) where file.name != Self.sharedFile {
            for chain in Self.chains(in: file) {
                #expect(Self.isCovered(chain.tokens),
                        "\(file.name):\(chain.line) 設了 navigationTitle 卻沒套 hidesCollapsedTitle()(大標題收合後會冒出小標題);標題一直在頂端的頁面請設 .inline")
            }
        }
    }

    @Test("toolbar(removing: .title) 只出現在共用設定")
    func onlyTheSharedSettingRemovesTheTitle() throws {
        for file in SourceScan.files(.features) where file.name != Self.sharedFile {
            #expect(!file.contains("toolbar(removing: .title)"), "\(file.name) 不要直接移除標題,改用 hidesCollapsedTitle()／hidesNavigationTitle()")
        }
        let shared = try SourceScan.file(Self.sharedFile)
        #expect(shared.contains("toolbar(removing: .title)"), "共用設定要用系統的 toolbar(removing: .title)")
        let collapsed = try #require(shared.declaration("struct", "HidesCollapsedTitle"))
        #expect(collapsed.contains("toolbar(removing:"))
        let hidden = try #require(shared.declaration("func", "hidesNavigationTitle"))
        #expect(hidden.contains("toolbar(removing: .title)"))
    }

    @Test("第一階 tab 的頂列與聊天畫面套用共用設定")
    func topBarAndConversationApplyIt() throws {
        #expect(try SourceScan.file("TopBarViews.swift").contains(".hidesCollapsedTitle(keepsSidebarTitle: true)"))
        #expect(try SourceScan.file("ConversationListContentBuilder.swift").contains(".hidesNavigationTitle()"))
    }

    @Test("聊天畫面頂端沒有自畫的標題、副標題與狀態文字")
    func conversationHasNoDrawnTitle() throws {
        let builder = try SourceScan.file("ConversationListContentBuilder.swift")
        let title = try #require(builder.declaration("struct", "ConversationNavigationTitle"))
        #expect(!title.contains("placement: .principal"), "聊天畫面頂端不放標題")
        #expect(!title.contains("*floatingGlass*"))
        #expect(!title.contains("*capsuleMaxWidth*") && !title.contains("*trailingReserve*"), "#714 的寬度上限與置中邏輯已隨標題移除")
        #expect(!title.contains(#""conversation.title""#))
        #expect(title.contains(".navigationTitle(title)"), "仍設標題文字給 VoiceOver 與視窗標題")
    }

    @Test("掃描:每個 navigationTitle 只看自己的修飾鏈,不借用下一個的設定")
    func chainDetectionStopsAtNextTitle() throws {
        let text = """
        a.navigationTitle("A")
        b.navigationTitle("B").hidesCollapsedTitle()
        """
        let chains = Self.chains(in: SourceFile(name: "S.swift", text: text))
        #expect(chains.count == 2)
        #expect(try !Self.isCovered(chains.element(at: 0).tokens))
        #expect(try Self.isCovered(chains.element(at: 1).tokens))
    }
}
