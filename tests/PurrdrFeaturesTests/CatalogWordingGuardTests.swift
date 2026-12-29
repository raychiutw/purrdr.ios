import Foundation
import Testing

/// 畫面文字的用詞守門:掃所有 String Catalog 的 key 與繁體中文。
/// 主機或 Agent 回傳的原文不在 catalog 裡(經 `%@` 帶入),所以不受限。
@Suite("String Catalog 用詞")
struct CatalogWordingGuardTests {
    static let catalogs = [
        "src/App/Purrdr/Localizable.xcstrings", "src/App/Purrdr/InfoPlist.xcstrings", "src/App/PurrdrWidgets/Localizable.xcstrings",
    ]

    /// (key, zh-Hant 的所有字串)。
    static func entries(_ path: String) throws -> [(key: String, chinese: [String])] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: path)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        return strings.map { key, value in
            var texts: [String] = []
            var states: [String] = []
            StringCatalogTests.collectUnits(
                (value["localizations"] as? [String: Any])?["zh-Hant"] as? [String: Any], into: &texts, states: &states)
            return (key, texts)
        }
    }

    @Test("繁體中文用「差異」「子 Agent」,不寫 diff、Subagent(#1717)", arguments: catalogs)
    func chineseUsesAgreedTerms(path: String) throws {
        for entry in try Self.entries(path) {
            for text in entry.chinese {
                let lowered = text.lowercased()
                #expect(
                    !["diff", "subagent", "sub-agent", "sub agent"].contains { lowered.contains($0) },
                    "「\(entry.key)」→「\(text)」")
            }
        }
    }

    @Test("畫面文字不再提已移除的「做完再送」(#1193、#1718)", arguments: catalogs)
    func noRemovedSendWhenDoneWording(path: String) throws {
        for entry in try Self.entries(path) {
            for text in entry.chinese + [entry.key] {
                let lowered = text.lowercased()
                #expect(
                    !["send when done", "send-when-done", "做完再送"].contains { lowered.contains($0) },
                    "「\(entry.key)」→「\(text)」")
            }
        }
    }
}
