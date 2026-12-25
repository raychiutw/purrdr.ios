import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 主機頁的其他對話來源狀態(#1603)。來源用虛構名稱:畫面只看狀態,不認名稱。
@MainActor
@Suite("主機頁:其他對話來源")
struct HostAgentSourcesTests {
    nonisolated static let states: [AgentSourceStatus.State] = [.available, .notRunning, .reconnectRequired, .unsupportedVersion, .unknown]

    static func source(_ state: AgentSourceStatus.State, id: String = "nimbus", name: String = "Nimbus") -> AgentSourceStatus {
        AgentSourceStatus(id: id, name: name, state: state)
    }

    static func snapshot(
        _ sources: [AgentSourceStatus], unreadiness: HerdrUnreadiness? = nil, agents: [Agent] = []
    ) -> HostSnapshot {
        var snapshot = HostSnapshot(version: unreadiness == nil ? "0.9.5" : "", agents: agents)
        snapshot.agentSources = sources
        snapshot.herdrUnreadiness = unreadiness
        return snapshot
    }

    /// 已讀過一次清單的 HTTPS 主機模型。
    static func loaded(_ snapshot: HostSnapshot) async -> HostsModel {
        let service = InMemoryHostService.serving(snapshots: [snapshot])
        let model = HostOverviewTests.httpsModel(connection: service.connection())
        await model.agentList.load()
        return model
    }

    @Test("沒設定任何來源:沒有來源列")
    func nothingConfigured() async {
        let overview = await Self.loaded(Self.snapshot([])).overview

        #expect(overview?.status == .online)
        #expect(overview?.sources == [])
    }

    @Test("主機回報的來源與狀態原樣帶到主機頁;主機狀態不受來源影響", arguments: states)
    func statesReachThePage(_ state: AgentSourceStatus.State) async {
        let overview = await Self.loaded(Self.snapshot([Self.source(state)])).overview

        #expect(overview?.status == .online)
        #expect(overview?.sources == [Self.source(state)])
    }

    @Test("herdr 沒好、有可用來源:清單照常,主機頁仍提醒 herdr 並可進設定", arguments: [
        HerdrUnreadiness.notInstalled, .notRunning, .undetermined,
    ])
    func herdrReminderStaysWithUsableSource(_ reason: HerdrUnreadiness) async {
        let model = await Self.loaded(Self.snapshot([Self.source(.available)], unreadiness: reason))

        #expect(model.agentList.list(for: .host(HostOverviewTests.buildBox.id))?.phase == .loaded)
        let overview = model.overview
        #expect(overview?.status == .herdrNotReady(reason))
        #expect(overview?.needsHerdrSetup == true)
        #expect(overview?.sources == [Self.source(.available)])
    }

    @Test("herdr 沒好、來源也不可用、沒有任何聊天:仍是 herdr 還沒準備好,來源狀態拿得到", arguments: [
        AgentSourceStatus.State.notRunning, .reconnectRequired, .unsupportedVersion,
    ])
    func sourcesSurviveWhenNothingIsUsable(_ state: AgentSourceStatus.State) async {
        let model = await Self.loaded(Self.snapshot([Self.source(state)], unreadiness: .notInstalled))

        #expect(model.agentList.list(for: .host(HostOverviewTests.buildBox.id))?.phase == .herdrNotReady(.notInstalled))
        #expect(model.overview?.status == .herdrNotReady(.notInstalled))
        #expect(model.overview?.sources == [Self.source(state)])
    }
}

/// 主機頁的列、處理步驟與指令(#1603)。指令以 purrdr.host 的 `orca/command.rs` 為準。
@Suite("主機頁:其他對話來源的列與步驟")
struct HostAgentSourceGuideTests {
    static func overview(_ status: HostOverview.Status, sources: [AgentSourceStatus]) -> HostOverview {
        HostOverview(
            sources: sources, host: .host(UUID()), name: "Studio", icon: .default, status: status, isReadOnlyDevice: false,
            connection: .https, herdrVersion: "0.9.5", showsHostService: true, showsLoginShell: true, hasHostSettings: true, isSaved: true)
    }

    private static func rows(_ overview: HostOverview) -> [HostHomeRow] {
        HostHomeLayout.settingsRows(for: overview, content: .all)
    }

    static let two = [
        AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .available),
        AgentSourceStatus(id: "cumulus", name: "Cumulus", state: .notRunning),
    ]

    @Test("每個來源一列,排在 ADE 之後;沒設定就沒有列")
    func oneRowPerSource() throws {
        #expect(try Self.rows(Self.overview(.online, sources: Self.two)).prefix(4) == [.ade, .source(Self.two.element(at: 0)), .source(Self.two.element(at: 1)), .connection])
        #expect(!Self.rows(Self.overview(.online, sources: [])).contains { if case .source = $0 { true } else { false } })
    }

    @Test("只有讀得到主機狀態時才有來源列(離線時的舊狀態不拿出來)", arguments: [
        (HostOverview.Status.demo, true), (.connecting, true), (.online, true), (.readOnly, true), (.herdrNotReady(.notInstalled), true),
        (.herdrTooOld(version: "0.9.0"), true), (.offline(message: "x", lastConnected: nil), false), (.needsPairing, false),
        (.needsReconfirmation, false),
    ])
    func rowVisibility(_ status: HostOverview.Status, _ shown: Bool) throws {
        let rows = Self.rows(Self.overview(status, sources: Self.two))

        #expect(try rows.contains(.source(Self.two.element(at: 1))) == shown)
    }

    struct Expected: Sendable {
        var state: AgentSourceStatus.State
        var value: String
        var opens: Bool
        var headline: String
        var steps: [String]
        var commands: [String?]
    }

    @Test("各狀態的列尾文字、能不能點、步驟與指令", arguments: [
        Expected(state: .available, value: "Connected", opens: false, headline: "Nimbus is connected.", steps: [], commands: []),
        Expected(
            state: .notRunning, value: "Not Running", opens: true, headline: "Nimbus isn’t running on this host.",
            steps: ["On that host, open Nimbus."], commands: [nil]),
        Expected(
            state: .reconnectRequired, value: "Needs Reconnecting", opens: true, headline: "Nimbus needs to be connected again.",
            steps: ["On that host, open Nimbus and connect it to Purrdr again."], commands: [nil]),
        Expected(
            state: .unsupportedVersion, value: "Update Needed", opens: true,
            headline: "This version of Nimbus doesn’t work with Purrdr yet.",
            steps: [
                "On that host, open Nimbus and update it to the newest version.",
                "On that host, open Terminal or PowerShell, paste this line, then press Enter.",
            ],
            commands: [nil, "purrdr update --yes"]),
        Expected(state: .unknown, value: "Unknown", opens: false, headline: "Purrdr can’t tell how Nimbus is doing.", steps: [], commands: []),
    ])
    func guide(_ expected: Expected) {
        let guide = AgentSourceGuide(AgentSourceStatus(id: "nimbus", name: "Nimbus", state: expected.state))

        #expect(guide.value == expected.value)
        #expect(guide.needsAction == expected.opens)
        #expect(guide.headline == expected.headline)
        #expect(guide.steps.map(\.text) == expected.steps)
        #expect(guide.steps.map(\.command) == expected.commands)
    }

    @Test("表裡有的來源(orca)重新連接給完整指令;名稱照主機給的")
    func orcaReconnectCommands() {
        let guide = AgentSourceGuide(AgentSourceStatus(id: "orca", name: "Orca", state: .reconnectRequired))

        #expect(guide.steps.map(\.text) == [
            // Orca 自己的終端機一定有 `orca` 指令,一般終端機不一定有。
            "On that host, open Orca. In Orca, open a new terminal, paste this line, then press Enter.",
            "Copy the link that appears.",
            "In the same window, paste this line, then press Enter.",
            "Paste the link you copied, then press Enter. The link stays hidden while you paste.",
        ])
        #expect(guide.steps.map(\.command) == ["orca pair --mobile --address 127.0.0.1", nil, "purrdr orca connect", nil])
    }

    @Test("表裡沒有的識別碼只給文字,不拼指令", arguments: ["nimbus", "Orca", "orca ", "orca;x", ""])
    func unlistedSourceHasNoCommands(_ id: String) {
        let guide = AgentSourceGuide(AgentSourceStatus(id: id, name: "Orca", state: .reconnectRequired))

        #expect(guide.steps.map(\.command) == [nil])
    }

    @Test("讀得到主機時狀態是最新的:有事要做的頁面說會自己更新;讀不到時改說不是最新的", arguments: [
        (HostOverview.Status.online, true), (.readOnly, true), (.demo, true), (.herdrNotReady(.notInstalled), true),
        (.herdrTooOld(version: "0.9.0"), true), (.connecting, false), (.offline(message: "x", lastConnected: nil), false),
        (.needsPairing, false), (.needsReconfirmation, false),
    ])
    func freshness(_ status: HostOverview.Status, _ isCurrent: Bool) {
        let stale = "Purrdr can’t reach this host right now, so this may be out of date."
        let waiting = AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .notRunning)
        let connected = AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .available)

        #expect(Self.overview(status, sources: [waiting]).sourcesAreCurrent == isCurrent)
        #expect(AgentSourceGuide(waiting, isCurrent: isCurrent).note == (isCurrent ? "This page updates by itself." : stale))
        #expect(AgentSourceGuide(connected, isCurrent: isCurrent).note == (isCurrent ? nil : stale))
    }
}
