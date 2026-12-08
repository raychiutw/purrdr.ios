import Foundation
import Testing

/// 聊天提問只剩提問卡一種介面(#1119、#807):畫面讀出選單、送按鍵作答的舊路徑不能加回。
/// 沒有 hook 請求(沒裝、讀不到、逾時)時,提問只顯示說明、安裝入口與「到終端機回答」,不出現可點選項。
@Suite("提問舊介面不留(原始碼守門)")
struct NoScreenQuestionAnswerGuardTests {
    private static func read(_ path: String) throws -> String {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    @Test("NeedsYouCard 的提問分支只有說明與入口,不畫選項、不送回答")
    func questionBranchRendersNoChoices() throws {
        let source = try Self.read("src/PurrdrFeatures/NeedsYouCard.swift")
        let start = try #require(source.range(of: "if prompt.isQuestionShaped {"), "找不到提問分支")
        let tail = source[start.upperBound...]
        let end = try #require(tail.range(of: "} else {"), "找不到提問分支的結尾")
        let branch = String(tail[..<end.lowerBound])
        for forbidden in ["optionRow", "answerRow", "model.answer", "OptionGroup", "prompt.options"] {
            #expect(!branch.contains(forbidden), "提問分支不可出現 \(forbidden)(舊的畫面作答介面)")
        }
        #expect(branch.contains("TerminalAnswerIntegrationOffer"))
        #expect(branch.contains("ClaudeHookOffer"))
        #expect(branch.contains("Answer this in the terminal."))
    }

    @Test("沒有為畫面提問服務的自訂作答(Type something)、聊聊(Chat about this)送出程式")
    func noTypedOrChatAnswerSending() throws {
        for path in ["src/PurrdrAgentFeatures/AnswerFlow.swift", "src/PurrdrAgentFeatures/ConversationModel.swift", "src/PurrdrFeatures/NeedsYouCard.swift"] {
            let source = try Self.read(path)
            for forbidden in ["typedAnswer", "customAnswer", "submitTyped", "answerTyped", "chatOption", "typeSomething"] {
                #expect(!source.contains(forbidden), "\(path) 不可出現 \(forbidden)")
            }
        }
    }
}
