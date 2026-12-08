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

    /// `if prompt.isQuestionShaped {` 之後、以大括號配對找到的整個區塊內容(含巢狀 else)。
    static func questionBranch(in source: String) throws -> String {
        let start = try #require(source.range(of: "if prompt.isQuestionShaped {"), "找不到提問分支")
        var depth = 1
        var index = start.upperBound
        while index < source.endIndex, depth > 0 {
            switch source[index] {
            case "{": depth += 1
            case "}": depth -= 1
            default: break
            }
            index = source.index(after: index)
        }
        #expect(depth == 0, "提問分支的大括號沒有配對")
        return String(source[start.upperBound..<source.index(before: index)])
    }

    /// 區塊裡每個「陳述式開頭的 view 名稱」(大寫開頭、後接括號的呼叫);修飾子(`.font(` 等)不算。
    static func viewNames(in branch: String) -> [String] {
        branch.split(separator: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let first = trimmed.first, first.isUppercase else { return nil }
            return String(trimmed.prefix { $0.isLetter || $0.isNumber })
        }
    }

    @Test("NeedsYouCard 的提問分支只有 Text、整合入口、hook 入口;沒有 Button、ForEach 或選項")
    func questionBranchRendersOnlyExplanationAndOffers() throws {
        let branch = try Self.questionBranch(in: try Self.read("src/PurrdrFeatures/NeedsYouCard.swift"))
        let allowed: Set = ["Text", "TerminalAnswerIntegrationOffer", "ClaudeHookOffer"]
        let names = Self.viewNames(in: branch)
        #expect(Set(names).isSubset(of: allowed), "提問分支出現不允許的 view:\(Set(names).subtracting(allowed).sorted())")
        for required in allowed {
            #expect(names.contains(required), "提問分支缺少 \(required)")
        }
        for forbidden in ["Button", "ForEach", "optionRow", "answerRow", "OptionGroup", "prompt.options", "model.answer", "Toggle", "Menu"] {
            #expect(!branch.contains(forbidden), "提問分支不可出現 \(forbidden)(舊的畫面作答介面)")
        }
        #expect(branch.contains("Answer this in the terminal."))
    }

    @Test("守門本身會抓到:分支裡塞 Button 迴圈、巢狀 else、另一個 view 都會被認出")
    func guardDetectsSmuggledViews() throws {
        let source = """
        if prompt.isQuestionShaped {
            Text("x")
            if cond { ForEach(options) { Button("a") { } } } else { OptionRowLabel() }
            CustomChoices(model: model)
        } else { Text("y") }
        """
        let branch = try Self.questionBranch(in: source)
        #expect(branch.contains("Button") && branch.contains("ForEach"))
        #expect(Self.viewNames(in: branch).contains("CustomChoices"))
        #expect(!branch.contains("Text(\"y\")"), "分支以大括號配對收尾,不是第一個 else")
    }

    @Test("提問形狀只在 NeedsYouCard 的這一處被 Features 畫面讀取(分支外不另寫提問選項 view)")
    func isQuestionShapedReadOnlyByNeedsYouCard() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "src/PurrdrFeatures")
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        var users: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("isQuestionShaped") || text.contains("isQuestionCard") { users.append(url.lastPathComponent) }
        }
        #expect(users == ["NeedsYouCard.swift"], "isQuestionShaped/isQuestionCard 只該被 NeedsYouCard 的提問分支用:\(users)")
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
