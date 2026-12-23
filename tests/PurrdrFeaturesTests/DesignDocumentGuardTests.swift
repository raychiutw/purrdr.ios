import Foundation
import Testing

/// DESIGN.md 只寫用途與規則,色值看由表格產生的 `docs/design/tokens.json`(#1595)。
@Suite("DESIGN.md 不抄色值")
struct DesignDocumentGuardTests {
    /// `#RRGGBB`／`#RRGGBBAA`、`0xRRGGBB`、`rgb()`、`srgb:`;三位數簡寫與 issue 編號分不出來,只擋含字母的。
    static func literals(in line: String) -> [String] {
        guard line.contains("#") || line.contains("0x") || line.contains("rgb") else { return [] }
        return line.matches(of: pattern).map { String($0.output) }
    }

    nonisolated(unsafe) static let pattern =
        /#(?:[0-9A-Fa-f]{8}|[0-9A-Fa-f]{6}|(?=[0-9]{0,2}[A-Fa-f])[0-9A-Fa-f]{3})(?![0-9A-Za-z])|0x[0-9A-Fa-f]{2,}|rgba?\(|srgb:/

    @Test("掃描器認得各種寫法,不把 issue 編號當色碼")
    func scannerWorks() {
        for sample in ["底 `#1C1C1E`", "#abc", "0x6D,0xB1", "rgba(118,118,128)", "srgb:0.4,0.6,0.5"] {  // colorHex:exempt 掃描器樣本
            #expect(!Self.literals(in: sample).isEmpty, "漏掉 \(sample)")
        }
        for sample in ["(#1416)", "#646", "#1595、#88", "## 顏色"] {
            #expect(Self.literals(in: sample).isEmpty, "誤判 \(sample)")
        }
    }

    @Test("DESIGN.md 沒有色值字面值")
    func designDocumentHasNoColorValues() throws {
        let text = try String(contentsOf: ColorHexGuardTests.root.appending(path: "DESIGN.md"), encoding: .utf8)
        let found = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().flatMap { index, line in
            Self.literals(in: String(line)).map { "第 \(index + 1) 行:\($0)" }
        }
        #expect(found.isEmpty, "色值只寫在色票表格,看 docs/design/tokens.json:\n\(found.joined(separator: "\n"))")
    }
}
