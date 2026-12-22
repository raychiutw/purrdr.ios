import Foundation
import Testing

/// 泡泡外的區塊與卡片共用一個卡片底 `raisedSurface`(#1560);`surface-inset` 只給泡泡裡的行內程式碼。
@Suite("區塊與卡片的底")
struct RaisedSurfaceUsageTests {
    @Test("泡泡外的區塊、卡片與選項列用共用的卡片底", arguments: [
        ("AgentFileCardView.swift", "AgentFileCardView"),
        ("AgentFileThumbnailView.swift", "AgentFileThumbnailView"),
        ("AgentImageCardView.swift", "AgentImageCardView"),
        ("AgentRequestCardViews.swift", "AgentRequestActionRow"),
        ("AgentRequestCardViews.swift", "PermissionApprovalCard"),
        ("ConversationView.swift", "ToolRunView"),
        ("DelegationViews.swift", "SubagentCardView"),
        ("DelegationViews.swift", "WorkflowCardView"),
        ("HostSentImageView.swift", "HostSentImageView"),
        ("MarkdownView.swift", "CodeBlockView"),
        ("QuestionCardViews.swift", "QuestionOptionLabel"),
        ("QuestionCardViews.swift", "QuestionReviewView"),
        ("QuestionCardViews.swift", "QuestionDockContent"),
        ("ShellRunView.swift", "ShellRunView"),
        ("UserFileCardView.swift", "UserFileCardView"),
    ])
    func cardsUseTheSharedSurface(file: String, type: String) throws {
        let declaration = try #require(try SourceScan.file(file).declaration("struct", type))
        #expect(declaration.contains("raisedSurface("), "\(type) 沒有用共用的卡片底")
    }

    @Test("`surface-inset` 只用在泡泡裡的行內程式碼")
    func insetIsOnlyForInlineCode() {
        let users = SourceScan.files(.features)
            .filter { file in file.tokens.contains { $0.text == "surfaceInset" } }
            .map(\.name).filter { !PaletteColorUsageTests.sources.contains($0) }
        #expect(users.sorted() == ["MarkdownTextSegmentView.swift"])
    }

    /// 逐處守住(#1560):一個型別裡有好幾處(圖片卡兩處、題號分頁與選項列…)時,拿掉任一處數目就少。
    @Test("卡片底與輸入框底一處都不能少", arguments: [
        ("AgentFileCardView.swift", "raisedSurface", 1),
        ("ComposerView.swift", "raisedSurface", 1),
        ("AgentFileThumbnailView.swift", "raisedSurface", 1),
        ("AgentImageCardView.swift", "raisedSurface", 2),
        ("AgentRequestCardViews.swift", "raisedSurface", 2),
        ("ConversationView.swift", "raisedSurface", 2),
        ("DelegationViews.swift", "raisedSurface", 2),
        ("HostSentImageView.swift", "raisedSurface", 2),
        ("MarkdownView.swift", "raisedSurface", 1),
        ("QuestionCardViews.swift", "raisedSurface", 4),
        ("ShellRunView.swift", "raisedSurface", 1),
        ("UserFileCardView.swift", "raisedSurface", 1),
        ("AgentRequestCardViews.swift", "requestField", 2), // 含宣告
        ("QuestionCardViews.swift", "requestField", 1),
    ])
    func everySurfaceStays(file: String, modifier: String, count: Int) throws {
        let found = try SourceScan.file(file).all.tokens.count { $0.text == modifier }
        #expect(found == count, "\(file) 的 \(modifier) 有 \(found) 處,應為 \(count)")
    }

    private func occurrences(of text: String, in file: String) throws -> Int {
        try SourceScan.file(file).all.tokens.map(\.text).joined().components(separatedBy: text).count - 1
    }

    /// 互動提示(展開箭頭、卡片尾箭頭、文字連結)是 `accent-text`(#1560)。
    @Test("展開箭頭一律用共用的 accent-text 寫法", arguments: [
        ("ConversationView.swift", 3), ("AgentFileCardView.swift", 1), ("DelegationViews.swift", 1),
    ])
    func disclosureGroupsShareTheRole(file: String, count: Int) throws {
        #expect(try occurrences(of: ".accentDisclosureIndicator()", in: file) == count)
        #expect(try SourceScan.file(file).all.tokens.count { $0.text == "DisclosureGroup" } == count)
    }

    /// 系統 `DisclosureGroup` 的箭頭不跟 tint 與前景色(截圖驗過),所以共用的寫法要自己畫箭頭。
    @Test("共用的展開列樣式畫 accent-text 的箭頭,並念出展開狀態")
    func disclosureStyleDrawsItsOwnChevron() throws {
        let style = try #require(try SourceScan.file("RaisedSurface.swift").declaration("struct", "AccentDisclosureGroupStyle"))
        #expect(style.contains("palette(.accentText)"))
        #expect(style.contains("accessibilityValue"))
        #expect(try occurrences(of: "disclosureGroupStyle(AccentDisclosureGroupStyle())", in: "RaisedSurface.swift") == 1)
    }

    @Test("卡片尾箭頭與文字連結用 accent-text", arguments: [
        ("DelegationViews.swift", "Image(systemName:)", "SubagentCardView"),
        ("DelegationViews.swift", "Image(systemName:)", "WorkflowCardView"),
        ("ConversationView.swift", "Loaded skill", "ConversationItemView"),
        ("ConversationView.swift", "chevron", "AwayDividerView"),
        ("QuestionCardViews.swift", "Show Preview", "QuestionPageView"),
        ("ComposerView.swift", "Send as a Normal Message", "DenyReasonHint"),
    ])
    func interactionHintsUseAccentText(file: String, what: String, type: String) throws {
        let declaration = try #require(try SourceScan.file(file).declaration("struct", type))
        #expect(declaration.contains("palette(.accentText)"), "\(type) 的 \(what) 沒有用 accent-text")
    }

    @Test("核准理由提示框是卡片底,不是系統色")
    func composerHintCardUsesTheSharedSurface() throws {
        let declaration = try #require(try SourceScan.file("ComposerView.swift").declaration("struct", "ComposerHintCard"))
        #expect(declaration.contains("raisedSurface("))
    }
}
