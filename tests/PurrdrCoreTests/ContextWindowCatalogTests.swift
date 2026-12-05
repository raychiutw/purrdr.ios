import Foundation
import PurrdrCore
import Testing

/// context 上限的模型目錄(host#143、ADR-0023):app 內建一份,與主機服務隨版本發行的 model-catalog.json 一致。
@Suite("context 上限的模型目錄")
struct ContextWindowCatalogTests {
    @Test("只有一種視窗的模型直接給上限", arguments: [
        ("claude-opus-4-5", 200_000), ("claude-sonnet-5-5", 1_000_000), ("claude-haiku-4-5-20251001", 200_000), ("gemini-3-pro", 1_048_576),
    ])
    func singleWindow(model: String, expected: Int) {
        #expect(ContextWindowCatalog.limit(forModel: model, tokens: 10_000) == expected)
    }

    @Test("有 200k 與 1M 兩種:取唯一大於等於已用 token 數的那個,分不出來不猜")
    func twoWindows() {
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-4-7", tokens: 140_000) == nil)
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-4-7", tokens: 200_000) == nil)
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-4-7", tokens: 250_000) == 1_000_000)
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-4-7", tokens: 1_200_000) == nil)
    }

    @Test("模型 id 帶 [1m] 一律是 1M")
    func oneMillionSuffix() {
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-4-7[1m]", tokens: 10_000) == 1_000_000)
    }

    @Test("比對 id 的開頭且後面接 -、[ 或結束,最長的勝出")
    func prefixMatching() {
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-4-1-20250805", tokens: 1) == 200_000)
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-4", tokens: 1) == 200_000)
        #expect(ContextWindowCatalog.limit(forModel: "claude-opus-45", tokens: 1) == nil)
    }

    @Test("查不到的模型或沒有模型是 nil")
    func unknown() {
        #expect(ContextWindowCatalog.limit(forModel: "gpt-5.5", tokens: 1) == nil)
        #expect(ContextWindowCatalog.limit(forModel: nil, tokens: 1) == nil)
    }

    @Test("內建目錄與主機服務發行的 model-catalog.json 一致")
    func builtInMatchesHostCatalog() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/model-catalog.json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let models = try #require(object["models"] as? [[String: Any]])
        let hostEntries = models.map { ContextWindowCatalog.Entry(id: $0["id"] as! String, windows: $0["windows"] as! [Int]) }
        #expect(ContextWindowCatalog.builtIn == hostEntries)
    }
}
