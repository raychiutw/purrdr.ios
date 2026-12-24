import Foundation
import PurrdrTestSupport
import Testing

/// effort 一律稱「推理強度」(GLOSSARY「推理強度」,#1554):程式、測試、catalog 與文件不留舊稱。
/// GLOSSARY.md 的「避免」用詞行必須列出舊稱,所以不掃它;CHANGELOG.md、DESIGN.md、AGENTS.md 與其他文件都掃。
@Suite("推理強度用詞守門")
struct EffortWordingGuardTests {
    static let avoided = ["投入程度", "思考深度", "思考強度"]

    private static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func files() -> [URL] {
        var result = ["DESIGN.md", "AGENTS.md", "CHANGELOG.md", "src/App/Purrdr/Localizable.xcstrings"].map { root.appendingPathComponent($0) }
        for folder in ["src", "tests", "docs"] {
            let base = root.appendingPathComponent(folder)
            guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where ["swift", "md", "html", "xcstrings"].contains(url.pathExtension) {
                // 這兩個檔案自己列出舊稱(本檔與 catalog 用詞守門的避免清單)。
                if ["EffortWordingGuardTests.swift", "StringCatalogTests.swift"].contains(url.lastPathComponent) { continue }
                result.append(url)
            }
        }
        return result
    }

    @Test("沒有任何檔案使用推理強度的舊稱")
    func noOldWording() throws {
        var hits: [String] = []
        for file in Self.files() {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for word in Self.avoided where text.containsBytes(word) { hits.append("\(file.path.replacingOccurrences(of: Self.root.path + "/", with: "")):\(word)") }
        }
        #expect(hits.isEmpty, "請改稱「推理強度」:\n\(hits.joined(separator: "\n"))")
    }
}
