import Foundation
import PurrdrTestSupport
import Testing

/// 測試不直接以數字下標或 `.first!`／`.last!` 取元素(#1681):超出範圍是整個測試行程當掉,其他測試的結果全部消失。
/// 改用 `try x.element(at:)`(只失敗那一條)、改寫用 `x.update(at:)`,或直接比較整個陣列。
/// 筆數在同一處已確定的(先檢查 `count`、固定長度)才可在該行寫 `// index:exempt <原因>`。
@Suite("測試數字下標守門")
struct NumericSubscriptGuardTests {
    /// 「識別字、`)`、`]`、`?`、`!` 緊接著 `[整數]`」;陣列常值與型別不會緊接在這些字元後面。
    private nonisolated(unsafe) static let subscriptPattern = /[\w\)\]\?!]\[[0-9]+\]/

    /// `.first!`／`.last!`:空集合同樣讓整個行程當掉。
    private nonisolated(unsafe) static let forcedPattern = /\.(first|last)!([^=]|$)/
    /// 例外要是註解並附原因。
    private nonisolated(unsafe) static let exemption = /\/\/\s*index:exempt\s+\S/

    private static func offends(_ line: Substring) -> Bool {
        // 快篩:大多數行沒有 `[` 也沒有 `!`,不進正規式。
        guard line.utf8.contains(UInt8(ascii: "[")) || line.utf8.contains(UInt8(ascii: "!")) else { return false }
        guard !line.drop(while: { $0 == " " }).hasPrefix("//") else { return false }
        guard line.firstMatch(of: subscriptPattern) != nil || line.firstMatch(of: forcedPattern) != nil else { return false }
        return !(line.contains("index:exempt") && line.firstMatch(of: exemption) != nil)
    }

    @Test("掃描規則:數字下標擋下;常值、具名下標與附原因的例外放行")
    func rule() {
        let offending = ["x" + "[0]", "host.items" + "[12].name", "f()" + "[1]", "a?" + "[0]", "b!" + "[2]", "c[\"k\"]" + "[0]", "a.first" + "!", "a.last" + "!.name", "x" + "[0]  // index:exempt", "x" + "[0]; log(\"index:exempt 在字串裡\")"]
        for text in offending { #expect(Self.offends(text[...]), "應擋下:\(text)") }
        let allowed = ["let a = [0]", "f([1, 2])", "x[index]", "x[count - 1]", "x" + "[0]  // index:exempt 固定長度", "[Int]", "a.first != nil"]
        for text in allowed { #expect(!Self.offends(text[...]), "不該擋:\(text)") }
    }

    @Test("單元測試與支援程式沒有數字下標")
    func testsUseElementAt() throws {
        let testsRoot = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var found: [String] = []
        for source in try SourceTree.swiftSources(under: testsRoot) {
            let path = source.url.path
            guard !path.contains("/PurrdrUITests/"), !path.contains("/PurrdrIOSTests/"),
                  source.url.lastPathComponent != "NumericSubscriptGuardTests.swift"
            else { continue }
            for (number, line) in source.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where Self.offends(line) {
                found.append("\(source.url.lastPathComponent):\(number + 1)")
            }
        }
        #expect(found.isEmpty, "改用 try x.element(at:)(見檔頭):\(found.joined(separator: ", "))")
    }
}
