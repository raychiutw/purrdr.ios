import Foundation
import PurrdrTestSupport
import Testing

/// 往下拉重新載入只有一個入口:直接用 `.refreshable` 時,畫面換掉會取消讀到一半的請求。
@Suite("往下拉重新載入的入口")
struct PullToReloadUsageTests {
    @Test("`.refreshable` 只在 PullToReload.swift")
    func onlyOneRefreshable() throws {
        let offenders = try SourceTree.swiftSources(under: ColorHexGuardTests.root.appending(path: "src"))
            .filter { $0.contains("refreshable {") }.map(\.url.lastPathComponent)
        #expect(offenders == ["PullToReload.swift"])
    }
}
