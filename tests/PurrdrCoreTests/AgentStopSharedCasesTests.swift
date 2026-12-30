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
        "停背景 Agent:有的只在等自己開的指令(2.1.358),一起停掉": .stopped(.idle),
        "停背景 Agent:全部都只在等自己開的指令,herdr 說閒著也停得掉": .stopped(.idle),
        "只剩在等自己開的指令的背景 Agent:回報個數,一個鍵都不送": .backgroundOnly(agents: 2, shells: 2),
        "窄畫面:任務被截斷、只剩一個空白,在等指令的列也被截斷": .backgroundOnly(agents: 3, shells: 3),
        "主回合在跑,背景 Agent 有的在等自己開的指令:只停主回合": .stoppedWithRemaining(agents: 2, shells: 1),
    ]

    /// 只停一個(#549)的案例:主機的結果 → app 顯示的結果。
    private static func expectedOne(_ name: String) -> SubagentStopResult? {
        let stopped: [String] = [
            "只停一個:移到那一列、打開確認是它才停,再關掉清單", "只停一個:名稱在清單上被截斷,打開才看得到全名",
            "只停一個:最後一個停掉之後清單是空的", "只停一個:窄畫面的提示折成兩行", "只停一個:傳統版面的清單下面還有輸入框,主回合照常在跑",
            "Antigravity 只停一個:往下選到它,詳細頁的識別碼對了才停", "Antigravity 只停一個:窄畫面",
            "Antigravity 只停一個:同名的打開看識別碼,不對就換下一個", "Antigravity 只停一個:畫面矮時先捲到最上面看識別碼",
        ]
        let outcomes: [SubagentStopOutcome: [String]] = [
            .alreadyEnded: [
                "只停一個:打開時它剛好自己結束,什麼都不停", "只停一個:按下停止時它剛好自己結束", "只停一個:清單上已經沒有它",
                "只停一個:傳統版面沒有它時也要關掉清單,Esc 只按一次", "Codex 只停一個:切過去時已經做完就不按 Esc",
                "Codex 只停一個:清單上沒有它,關掉清單", "Antigravity 只停一個:打開時已經做完就不停,關掉詳細頁",
                "Antigravity 只停一個:清單上沒有它就什麼都不送",
            ],
            .ambiguous: ["只停一個:清單上有兩個同名的,不猜"],
            .unreadable: [
                "只停一個:同名但種類不同,不停", "只停一個:游標移過去之前清單變了,停在別的上面,不停",
                "只停一個:沒有輸入框(對話框或面板開著),一個鍵都不送", "Codex 只停一個:清單打開了但讀不懂,關掉清單",
                "Antigravity 只停一個:詳細頁讀不懂,關掉詳細頁",
            ],
            .unconfirmed: [
                "只停一個:要求停止後它還在,結果不明", "只停一個:停止之後清單上還有被截斷的它", "只停一個:按下停止時清單被人關掉,字落進輸入框",
            ],
            .inputNotEmpty: [
                "只停一個:輸入框裡有使用者的字,一個鍵都不送", "Codex 只停一個:輸入框有草稿時什麼都不送",
                "Antigravity 只停一個:輸入框有草稿時什麼都不送",
            ],
            .unsupported: [
                "Codex 只停一個:沒有這個指令時收回打的字", "Codex 只停一個:認不得的畫面什麼都不送",
                "Codex 只停一個:使用者自己開著清單時什麼都不送", "Antigravity 只停一個:認不得的畫面什麼都不送",
            ],
        ]
        if stopped.contains(name) { return .init(outcome: .stopped) }
        let commands: [String: Bool] = [
            "Codex 只停一個:切到那一個按 Esc,再切回原本的那一段": false, "Codex 只停一個:窄畫面的識別碼折成兩行": false,
            "Codex 只停一個:狀態列看不出切回哪一段時,看清單上目前的是哪一段": false,
            "Codex 只停一個:停了但切不回原本的那一段,說畫面還留在那裡": true,
        ]
        if let isLeftOnAgent = commands[name] {
            return .init(outcome: .stopped, leftovers: .init(commands: .count(1), isLeftOnAgent: isLeftOnAgent))
        }
        // 沒停成也可能還留在那一段:照樣要提醒切回去。
        if name == "Codex 只停一個:那一個正在等核准時不按鍵,說畫面還留在那裡" {
            return .init(outcome: .unreadable, leftovers: .init(isLeftOnAgent: true))
        }
        return outcomes.first { $0.value.contains(name) }.map { .init(outcome: $0.key) }
    }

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
        #expect(Set(names) == Set(Self.expected.keys).union(try Self.oneNames()))
        for name in try Self.oneNames() { #expect(Self.expectedOne(name) != nil, "\(name) 沒有預期") }
    }

    private static func oneNames() throws -> [String] {
        try cases().filter { $0["stop_one"] != nil }.compactMap { $0["name"] as? String }
    }

    @Test("只停一個的案例:wire 上的結果解碼後,顯示的是預期的那一個", arguments: (try? oneNames()) ?? [])
    func stopOne(_ name: String) async throws {
        let item = try #require(try Self.cases().first { $0["name"] as? String == name })
        var wire = try #require(item["expect"] as? [String: Any])
        wire["type"] = "agent.stop.result"
        wire["request_id"] = "r1"
        wire["target"] = "agent"
        // 主機只有 Codex 停掉時帶 `leaves_shells`。
        if item["agent"] as? String == "codex", wire["outcome"] as? String == "stopped" { wire["leaves_shells"] = true }
        let result = try JSONDecoder().decode(
            HostServiceProtocol.AgentStopResult.self, from: JSONSerialization.data(withJSONObject: wire))
        let connection = FakeHostConnection()
        await connection.stub(.agentStop, AgentStopReport(result))

        let shown = await PromptDelivery(client: HerdrClient(connection: connection))
            .stopSubagent(paneID: "w1:pA", agentID: "a", session: nil)

        #expect(shown == Self.expectedOne(name))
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
