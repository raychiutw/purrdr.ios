import Foundation
import Testing

@testable import PurrdrCore

/// 共用案例 `screen-agents-status-cases.json` 的 status_bar:主機算的 `bottom_rows` 原樣進到 app 的 `ReportedStatusBar`,`screen_rows` 同(#1378);
/// found 以外的結果沒有這欄,app 也不得有列數(寧可不隱藏)。
@Suite("共用案例:狀態列的 bottom_rows")
struct StatusBarBottomRowsSharedCasesTests {
    private static func statusBarCases() throws -> [[String: Any]] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/screen-agents-status-cases.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        return cases.filter { $0["kind"] as? String == "status_bar" }
    }

    @Test("found 的案例:app 的 bottomRows 等於案例的 bottom_rows;其餘沒有列數")
    func bottomRowsMatchCases() throws {
        let cases = try Self.statusBarCases()
        var withRows = 0
        var failures: [String] = []
        for item in cases {
            let name = item["name"] as? String ?? ""
            let expected = try #require(item["expected"] as? [String: Any])
            let data = try JSONSerialization.data(withJSONObject: expected)
            let wire = try JSONDecoder().decode(HostServiceProtocol.StatusBarReading.self, from: data)
            let expectedRows = expected["bottom_rows"] as? Int
            if expectedRows != nil { withRows += 1 }
            let bar = ReportedStatusBar(wire)
            if bar?.bottomRows != expectedRows { failures.append("\(name): bottomRows \(String(describing: bar?.bottomRows)) != \(String(describing: expectedRows))") }
            let expectedScreen = expected["screen_rows"] as? Int
            if bar?.screenRows != expectedScreen { failures.append("\(name): screenRows \(String(describing: bar?.screenRows)) != \(String(describing: expectedScreen))") }
        }
        #expect(withRows >= 10, "共用案例至少要有 10 個帶 bottom_rows")
        #expect(failures.isEmpty, "\(failures)")
    }
}
