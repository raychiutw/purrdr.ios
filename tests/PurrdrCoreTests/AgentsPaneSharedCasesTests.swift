import Foundation
import Testing

@testable import PurrdrCore

/// 共用案例 `screen-agents-status-cases.json` 的 agents_pane:主機判讀的列原樣進到 app;
/// 在等自己開的背景工作的列帶 `waiting_on`(purrdr.host#578),畫面據此不顯示固定是 0 的經過時間。
@Suite("共用案例:背景 agents 窗格")
struct AgentsPaneSharedCasesTests {
    @Test("逐案:任務、種類與 waiting_on 和案例一致")
    func rowsMatchCases() throws {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/screen-agents-status-cases.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]]).filter { $0["kind"] as? String == "agents_pane" }
        var waiting = 0
        var failures: [String] = []
        for item in cases {
            let expected = try #require(item["expected"] as? [String: Any])
            let wire = try JSONDecoder().decode(
                HostServiceProtocol.AgentsPaneReading.self, from: JSONSerialization.data(withJSONObject: expected))
            let rows = ReportedAgentsPane(wire)?.rows ?? []
            let wanted = expected["rows"] as? [[String: Any]] ?? []
            waiting += wanted.count { $0["waiting_on"] != nil }
            let same = rows.map { [$0.kind, $0.task, $0.waitingOn ?? "-"] }
                == wanted.map { [$0["kind"] as? String ?? "", $0["task"] as? String ?? "", $0["waiting_on"] as? String ?? "-"] }
            if !same { failures.append(item["name"] as? String ?? "") }
        }
        #expect(waiting > 0, "案例裡要有在等背景工作的列")
        #expect(failures.isEmpty, "\(failures)")
    }
}
