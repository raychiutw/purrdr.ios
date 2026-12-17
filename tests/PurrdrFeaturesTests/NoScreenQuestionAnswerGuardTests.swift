import Foundation
import Testing

/// 「需要你」的畫面判讀屬於主機(ADR-0037、spec #1401):app 不讀 Pane 畫面找題目與選項,也不送按鍵作答。
/// 沒有 hook 的 Pane 由主機判讀畫面後以 `agent_requests`(`source: screen`)送來;主機判讀不了是 `terminal_only`,
/// 只顯示說明、安裝入口與「到終端機回答」。舊的畫面判讀、逐鍵作答的型別不能加回來。
@Suite("需要你的畫面判讀不留在 app(原始碼守門)")
struct NoScreenQuestionAnswerGuardTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// `src/` 底下每個 Swift 檔(路徑與內容)。
    private static func sources() throws -> [(path: String, text: String)] {
        let src = root.appending(path: "src")
        let files = FileManager.default.enumerator(at: src, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return try files.filter { $0.pathExtension == "swift" }.map { ($0.path, try String(contentsOf: $0, encoding: .utf8)) }
    }

    @Test("src 沒有畫面判讀與逐鍵作答的型別", arguments: [
        "BlockedPrompt", "BlockedPromptParser", "AnswerKeys", "AnswerFlow", "NeedsYouCard", "PermissionOptionKind",
        "AnswerDialect", "AnswerNotice", "PromptOptionState", "AnsweredCardAnchor", "hidesScreenPrompt", "suppressesScreenPrompt",
    ])
    func noScreenAnswerTypes(token: String) throws {
        let hits = try Self.sources().filter { $0.text.contains(token) }.map(\.path)
        #expect(hits.isEmpty, "\(token) 又出現在:\(hits)")
    }
}
