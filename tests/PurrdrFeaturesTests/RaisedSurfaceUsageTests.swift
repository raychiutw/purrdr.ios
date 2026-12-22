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
            .map(\.name).filter { $0 != PaletteColorUsageTests.source }
        #expect(users.sorted() == ["MarkdownTextSegmentView.swift"])
    }
}
