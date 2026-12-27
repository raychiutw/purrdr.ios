import Foundation
@testable import PurrdrDesign
import Testing

/// 匯出的設計資料要跟表格一致:手改匯出檔、或改了表格沒重產,都會紅(#1595)。
@Suite("設計資料匯出", .serialized)
struct DesignExportTests {
    static let folder = ColorHexGuardTests.root.appending(path: "docs/design")

    static func check(_ name: String, _ expected: String) throws {
        let file = folder.appending(path: name)
        if ProcessInfo.processInfo.environment["UPDATE_PALETTE"] == "1" {
            try expected.write(to: file, atomically: true, encoding: .utf8)
        }
        let actual = try String(contentsOf: file, encoding: .utf8)
        #expect(actual == expected, "docs/design/\(name) 與色票表格不一致,執行 \(DesignExport.regenerate) 重產")
    }

    @Test("tokens.json 由表格產生")
    func json() throws { try Self.check("tokens.json", try DesignExport.json()) }

    @Test("tokens.css 由表格產生")
    func css() throws { try Self.check("tokens.css", DesignExport.css()) }

    @Test("兩個匯出檔都標明只含顏色,免得拿去覆蓋設計端的完整檔案")
    func saysColorsOnly() throws {
        for name in ["tokens.json", "tokens.css"] {
            let text = try String(contentsOf: Self.folder.appending(path: name), encoding: .utf8)
            #expect(text.contains("只含顏色"), "\(name)")
        }
    }

    @Test("兩個匯出檔都含全部 token")
    func containsEveryToken() throws {
        let json = try String(contentsOf: Self.folder.appending(path: "tokens.json"), encoding: .utf8)
        let css = try String(contentsOf: Self.folder.appending(path: "tokens.css"), encoding: .utf8)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let entries = try #require((root["color"] as? [String: Any])?["tokens"] as? [[String: Any]])
        #expect(entries.compactMap { $0["name"] as? String } == Token.allCases.map(\.rawValue))
        let light = try #require(css.components(separatedBy: "\n}").first)
        let dark = try #require(css.components(separatedBy: "\n}").dropFirst().first)
        for token in Token.allCases {
            #expect(light.contains("--\(token.rawValue): "), "淺色缺 \(token.rawValue)")
            #expect(dark.contains("--\(token.rawValue): "), "深色缺 \(token.rawValue)")
        }
    }
}
