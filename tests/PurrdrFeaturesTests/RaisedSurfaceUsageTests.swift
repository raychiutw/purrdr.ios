import Foundation
import Testing
@testable import PurrdrDesign

/// 泡泡外的區塊與卡片一律說自己是卡片(`card`)或框(`box`),底色由容器決定(#1560、#1596)。
@Suite("區塊與卡片的底")
struct RaisedSurfaceUsageTests {
    @Test("泡泡外的區塊、卡片與選項列用共用的卡片底", arguments: [
        ("AgentFileCardView.swift", "AgentFileCardView"),
        ("AgentFileThumbnailView.swift", "AgentFileThumbnailView"),
        ("AgentImageCardView.swift", "AgentImageCardView"),
        ("AgentRequestCardViews.swift", "AgentRequestActionRow"),
        ("AgentRequestCardViews.swift", "PermissionApprovalCard"),
        ("ConversationView.swift", "ToolCardSurface"),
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
        #expect(declaration.contains(".card(") || declaration.contains(".box("), "\(type) 沒有用共用的卡片底")
    }

    @Test("工具步驟與提問結果的卡片都套同一個卡片底", arguments: ["ToolRunView", "ToolStepsCard"])
    func toolContentUsesTheToolCard(type: String) throws {
        let declaration = try #require(try SourceScan.file("ConversationView.swift").declaration("struct", type))
        #expect(declaration.contains("ToolCardSurface()"), "\(type) 沒有套工具卡片底")
    }

    @Test("泡泡裡的行內程式碼底只有 Markdown 文字段會用")
    func inlineCodeFillIsOnlyForMarkdownText() {
        let users = SourceScan.files(.features)
            .filter { file in file.tokens.contains { $0.text == "appInlineCode" } }
            .map(\.name)
        #expect(users.sorted() == ["MarkdownTextSegmentView.swift"])
    }

    /// 逐處守住(#1560):一個型別裡有好幾處(圖片卡兩處、題號分頁與選項列…)時,拿掉任一處數目就少。
    @Test("卡片底與輸入框底一處都不能少", arguments: [
        ("AgentFileCardView.swift", "surface", 1),
        ("ComposerView.swift", "surface", 2),
        ("ComposerImageViews.swift", "surface", 3),
        ("ModelCapsule.swift", "surface", 1),
        ("VideoAttachmentView.swift", "surface", 1),
        ("AgentFileThumbnailView.swift", "surface", 1),
        ("AgentImageCardView.swift", "surface", 2),
        ("AgentRequestCardViews.swift", "surface", 2),
        ("ConversationView.swift", "surface", 2),
        ("DelegationViews.swift", "surface", 2),
        ("HostSentImageView.swift", "surface", 2),
        ("MarkdownView.swift", "surface", 1),
        ("QuestionCardViews.swift", "surface", 4),
        ("ShellRunView.swift", "surface", 1),
        ("UserFileCardView.swift", "surface", 1),
        ("AgentRequestCardViews.swift", "requestField", 2), // 含宣告
        ("QuestionCardViews.swift", "requestField", 1),
    ])
    func everySurfaceStays(file: String, modifier: String, count: Int) throws {
        let source = try SourceScan.file(file)
        let found = modifier == "surface"
            ? source.matches(".card(").count + source.matches(".box(").count
            : source.all.tokens.count { $0.text == modifier }
        #expect(found == count, "\(file) 的 \(modifier) 有 \(found) 處,應為 \(count)")
    }

    private func occurrences(of text: String, in file: String) throws -> Int {
        try SourceScan.file(file).all.tokens.map(\.text).joined().components(separatedBy: text).count - 1
    }

    /// 系統控制項優先:`DisclosureGroup` 的箭頭用系統色(tint 與前景色都染不到,截圖驗過),不自畫展開列。
    @Test("展開列用系統的 DisclosureGroup,不自畫樣式", arguments: [
        "ConversationView.swift", "AgentFileCardView.swift", "DelegationViews.swift", "GuideCard.swift",
    ])
    func disclosureGroupsStaySystem(file: String) throws {
        let tokens = try SourceScan.file(file).all.tokens.map(\.text)
        #expect(!tokens.contains { $0.contains("DisclosureGroupStyle") || $0 == "accentDisclosureIndicator" || $0 == "disclosureGroupStyle" })
    }

    /// 互動提示(卡片尾箭頭、文字連結)是 `accent-text`(#1560)。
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

    /// 子 Agent、Workflow 的描述是不能點的文字,不可染成互動色。
    @Test("委派的描述文字是次要色,不是 accent-text")
    func delegationDetailIsSecondaryText() throws {
        #expect(try occurrences(of: "Text(detail).font(.subheadline).foregroundStyle(.palette(.accentText))", in: "DelegationViews.swift") == 0)
        let card = try #require(try SourceScan.file("DelegationViews.swift").declaration("struct", "WorkflowCardView"))
        #expect(!card.contains("foregroundStyle(.palette(.accentText))"))
    }

    @Test("核准理由提示框是卡片底,不是系統色")
    func composerHintCardUsesTheSharedSurface() throws {
        let declaration = try #require(try SourceScan.file("ComposerView.swift").declaration("struct", "ComposerHintCard"))
        #expect(declaration.contains(".card("))
    }
}
