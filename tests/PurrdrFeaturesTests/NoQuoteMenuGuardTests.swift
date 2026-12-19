import Foundation
import Testing

/// 訊息選單的「回覆」取代文字選單的「引用」「引用整則」(#1525、#1522 Q7):`src/` 不能再把它們加回來。
/// 引用進輸入框的機制(`ConversationModel.quote`)留著,只給「回覆」用。
@Suite("訊息選單沒有引用(原始碼守門)")
struct NoQuoteMenuGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 禁用的字串字面值(含 String Catalog 的 key)。
    static let forbidden = ["\"Quote\"", "\"Quote Message\"", "text.quote"]

    @Test("src 沒有「Quote」「Quote Message」選單項目")
    func noQuoteMenuItems() throws {
        let files = FileManager.default.enumerator(at: Self.root.appending(path: "src"), includingPropertiesForKeys: nil)
        var hits: [String] = []
        while let url = files?.nextObject() as? URL {
            guard ["swift", "xcstrings"].contains(url.pathExtension) else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for needle in Self.forbidden where text.contains(needle) { hits.append("\(url.lastPathComponent): \(needle)") }
        }
        #expect(hits.isEmpty, "引用已由訊息選單的「回覆」取代:\(hits)")
    }
}
