import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 共用案例 `agent-stop-cases.json`(purrdr.host#429):主機對每個情境回的結果,app 各有明確的預期。
/// 主機新增案例而這裡沒寫預期就紅。
@Suite("共用案例:agent.stop 的結果")
struct AgentStopSharedCasesTests {
    static let expected: [String: StopOutcome] = [
        "主回合在跑:送一次 Esc,確認停下": .stopped(.idle),
        "主回合與背景子代理都在跑:只停主回合,回報還在跑的子代理": .stoppedWithRemaining(agents: 1, shells: 1),
        "主回合在跑:畫面重畫較慢,多讀幾次才確認": .stopped(.idle),
        "Esc 之後主回合還在跑:不再送第二次": .stillWorking,
        "只剩背景子代理:回報個數,一個鍵都不送": .backgroundOnly(agents: 1, shells: 0),
        "中斷主回合後只剩背景子代理:回報個數,一個鍵都不送": .backgroundOnly(agents: 1, shells: 1),
        "只有背景指令:沒有可停的,回報指令數": .nothingRunning(shells: 1),
        "歷史訊息裡以「·」開頭且含「…」的行不是主回合在跑": .nothingRunning(shells: 0),
        "狀態列下方縮排的「·」行也不是": .nothingRunning(shells: 0),
        "閒置:沒有可停的,不送 Esc": .nothingRunning(shells: 0),
        "等回覆:不送任何鍵": .needsAnswer,
        "等回覆:停背景子代理也不送任何鍵": .needsAnswer,
        // 主回合 unreadable:退回既有的 Esc 路徑(主機 ADR-0037 允許;這裡的快照是閒置,所以一鍵不送)。
        "畫面是面板、判不出主回合:不送": .stopped(.done),
        "讀不到畫面:不送": .stopped(.done),
        "停背景子代理:看到確認提示才送第二次,再確認停下": .stopped(.idle),
        "停背景子代理:停掉後 Claude 自己開新回合,仍算停下": .stoppedWithRemaining(agents: 0, shells: 1),
        "停背景子代理:提示晚一點才出現": .stopped(.idle),
        "停背景子代理:沒看到確認提示就不送第二次": .backgroundStillRunning(agents: 1),
        "停背景子代理:第二次之後還在跑": .backgroundStillRunning(agents: 1),
        "停背景子代理:只有背景指令停不掉,一個鍵都不送": .nothingRunning(shells: 1),
        "停背景子代理:沒有背景子代理": .nothingRunning(shells: 0),
        "停背景子代理:畫面判不出來,不送": .unreadable,
        // unsupported:主回合退回 app 送 Esc(這裡的快照是閒置,所以一鍵不送);背景沒有後備。
        "Codex 不由主機停": .stopped(.done),
        "Antigravity 不由主機停": .failed,
    ]

    private static func cases() throws -> [[String: Any]] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/agent-stop-cases.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(root["cases"] as? [[String: Any]])
    }

    @Test("每個案例都有預期,沒有多出來的")
    func everyCaseHasExpectation() throws {
        let names = try Self.cases().compactMap { $0["name"] as? String }
        #expect(names.count == Set(names).count, "案例名稱重複就對不到預期")
        #expect(Set(names) == Set(Self.expected.keys))
    }

    @Test("逐案:wire 上的結果解碼後,停止的回報是預期的那一個", arguments: expected.keys.sorted())
    func outcome(_ name: String) async throws {
        let item = try #require(try Self.cases().first { $0["name"] as? String == name })
        var wire = try #require(item["expect"] as? [String: Any])
        let target = try #require((item["target"] as? String).flatMap(AgentStopTarget.init(rawValue:)))
        wire["type"] = "agent.stop.result"
        wire["request_id"] = "r1"
        wire["target"] = target.rawValue
        let result = try JSONDecoder().decode(
            HostServiceProtocol.AgentStopResult.self, from: JSONSerialization.data(withJSONObject: wire))

        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures([.agentStop])
        await connection.stub(.agentStop, AgentStopReport(result))
        var snapshot = try #require(try JSONSerialization.jsonObject(with: Fixtures.data("session.snapshot.ndjson")) as? [String: Any])
        SnapshotEdit.agent("w1:pA", in: &snapshot) { $0["agent_status"] = "done" }
        await connection.expect(.snapshot, wire: try JSONSerialization.data(withJSONObject: snapshot))

        let outcome = await PromptDelivery(client: HerdrClient(connection: connection))
            .stop(paneID: "w1:pA", target: target, session: nil)

        #expect(outcome == Self.expected[name])
    }
}
