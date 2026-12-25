import Foundation
import PurrdrTestSupport
import Testing

/// UI 測試固定秒數等待的守門(#1683):固定等待只在沒有任何可觀察的完成訊號時留下,每一處要在前面寫
/// `// fixedWait: 原因`,數量只能減少。否定斷言要在看得到的錨點之後直接看 `exists`,不要等滿一段時間。
@Suite("UI 測試固定等待守門")
struct UITestFixedWaitGuardTests {
    /// 目前留下的固定等待:檔案卡片讀根目錄(`ConversationUITests`)、「需要你」橫幅不自動消失(`NeedsYouBannerUITests`)。
    static let ceiling = 2

    private static var uiTestsRoot: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "PurrdrUITests")
    }

    /// 是不是固定等待:睡覺,或等滿期限的否定斷言。
    private static func isFixedWait(_ line: Substring) -> Bool {
        let code = line.trimmingCharacters(in: .whitespaces)
        if code.hasPrefix("//") { return false }
        if code.contains("Thread.sleep") || code.contains("Task" + ".sleep") { return true }
        return code.contains("XCTAssertFalse(") && (code.contains(".waitUntilExists(") || code.contains("UITestWait.until("))
    }

    @Test("每一處固定等待都寫了原因,而且數量不超過上限")
    func fixedWaitsAreExplainedAndCapped() throws {
        var found = 0
        var unexplained: [String] = []
        for source in try SourceTree.swiftSources(under: Self.uiTestsRoot) {
            let lines = source.text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, line) in lines.enumerated() where Self.isFixedWait(line) {
                found += 1
                // 原因寫在上方連續的註解裡。
                let comments = lines[..<index].reversed().prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                if !comments.contains(where: { $0.contains("// fixedWait:") }) {
                    unexplained.append("\(source.url.lastPathComponent):\(index + 1)")
                }
            }
        }
        #expect(unexplained.isEmpty, "\(unexplained):固定等待要改成等可觀察的狀態;做不到才在上方寫 // fixedWait: 原因")
        #expect(found == Self.ceiling, "固定等待有 \(found) 處,上限是 \(Self.ceiling):增加不被允許;減少時把 ceiling 調低")
    }
}
