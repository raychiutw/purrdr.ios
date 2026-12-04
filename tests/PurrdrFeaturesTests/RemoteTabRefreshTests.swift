import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 回歸(商店版回報:聊天列表不重整,#810):主機上開／關了 Tab 但事件沒有送到時,聊天列表(Spaces 的列)仍要跟上。
/// 0.55.3 訂閱成功後只靠事件重讀,漏掉就一直停在舊列;現在訂閱期間每 30 秒重讀。
/// SSH 與 HTTPS 主機在這一層是同一條路徑(都是主機服務,#783)。
@MainActor
@Suite("聊天列表:漏掉事件時遠端開關的 Tab", .timeLimit(.minutes(1)))
struct RemoteTabRefreshTests {
    /// 錄製的快照;`extraTab` 時多一個只有終端機的 Tab(主機上新開的)。
    static func snapshot(extraTab: Bool) -> Data {
        Fixtures.modifiedLine("session.snapshot.ndjson") { line in
            guard extraTab, var result = line["result"] as? [String: Any], var snapshot = result["snapshot"] as? [String: Any] else { return }
            snapshot["tabs"] = (snapshot["tabs"] as? [[String: Any]] ?? []) + [[
                "tab_id": "w1:tZ", "workspace_id": "w1", "number": 11, "label": "3", "focused": false, "pane_count": 1, "agent_status": "unknown",
            ]]
            snapshot["panes"] = (snapshot["panes"] as? [[String: Any]] ?? []) + [[
                "pane_id": "w1:pZ", "terminal_id": "term_z", "workspace_id": "w1", "tab_id": "w1:tZ", "focused": false,
                "cwd": "/tmp/scratch", "agent_status": "unknown", "revision": 0,
            ]]
            result["snapshot"] = snapshot
            line["result"] = result
        }
    }

    @Test("主機新開 Tab、之後關掉,兩次都沒有事件:到了重讀時間列表就跟上")
    func missedTabEventsAreRecovered() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Self.snapshot(extraTab: false))
        await connection.expectSubscription(wire: Fixtures.data("events.subscribe.started.ndjson"))
        await connection.expect(.snapshot, wire: Self.snapshot(extraTab: false))
        let ticks = ResyncTicks()
        let client = HerdrClient(connection: connection)
        let updates = HostUpdates(client: client, resyncSleep: ticks.sleep)
        let host = HostSelection.host(UUID())
        let model = MergedAgentListModel()
        model.update(
            sources: [.init(
                host: host, name: "Studio", icon: .default, list: AgentListModel(updates: updates, host: host),
                actions: WorkspaceActionsModel(client: client, preferences: InMemoryChatPreferencesStore()))],
            selected: host)
        let task = Task { await model.run() }
        defer { task.cancel() }
        let listed: @MainActor @Sendable () -> Bool = { model.spacesSections.flatMap(\.tabs).contains { $0.key == "w1:tZ" } }
        try await waitUntil { await connection.requests.count == 3 }
        #expect(!listed())

        await connection.expect(.snapshot, wire: Self.snapshot(extraTab: true))
        ticks.fire()
        try await waitUntil { await listed() }

        await connection.expect(.snapshot, wire: Self.snapshot(extraTab: false))
        ticks.fire()
        try await waitUntil { await !listed() }
    }
}

/// 手動推進的定期重讀計時。
private final class ResyncTicks: Sendable {
    private let signal = WakeSignal()
    var sleep: Sleep { { [signal] _ in try await signal.wait(atMost: nil) } }
    func fire() { signal.wake() }
}
