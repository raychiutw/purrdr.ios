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

    @Test("herdr 沒好、有可用來源:整台主機是可以用的,Agent 設定照常(#1716)", arguments: [
        HerdrUnreadiness.notInstalled, .notRunning, .undetermined,
    ])
    func usableSourceMakesHostReady(_ reason: HerdrUnreadiness) async throws {
        let model = await Self.loaded(Self.snapshot([Self.source(.available)], unreadiness: reason))

        #expect(model.agentList.list(for: .host(HostOverviewTests.buildBox.id))?.phase == .loaded)
        let overview = try #require(model.overview)
        #expect(overview.status == .online)
        #expect(overview.sources == [Self.source(.available)])
        #expect(HostHomeLayout.showsAgents(overview))
        #expect(overview.ades.newChat == .onHost(overview.ades.tools.filter(\.isUsable)))
    }

    @Test("herdr 太舊、有可用來源:不擋整台主機;herdr 那一列仍寫要更新")
    func tooOldHerdrDoesNotBlockHost() async throws {
        var snapshot = Self.snapshot([Self.source(.available)])
        snapshot.version = "0.9.0"
        let overview = try #require(await Self.loaded(snapshot).overview)

        #expect(overview.status == .online)
        #expect(overview.herdrNeedsUpdate)
        let row = ADERowContent(ADEStatus(id: "herdr", name: "herdr", state: .available), overview: overview)
        #expect(row.value == "Update Needed")
        #expect(row.needsAttention)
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

/// 主機頁的 ADE 區、步驟與指令(#1603、#1700)。
@Suite("主機頁:ADE 的列與步驟")
struct HostADEGuideTests {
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

    static let ades = [
        ADEStatus(id: "herdr", name: "herdr", state: .available, version: "0.9.5"), ADEStatus(id: "orca", name: "Orca", state: .notInstalled),
    ]

    @Test("主機能查詢時:ADE 自成一區,合併區塊不再有 ADE 與來源列;還沒讀到也先占好位置", arguments: [
        ADEStatusModel.Content.loading, .loaded(ades),
    ])
    func adesHaveTheirOwnSection(_ ades: ADEStatusModel.Content) {
        var content = HostHomeContent.all
        content.ades = ades
        let overview = Self.overview(.online, sources: Self.two)

        #expect(HostHomeLayout.sections(for: overview, content: content).prefix(2) == [.status, .ades])
        #expect(HostHomeLayout.settingsRows(for: overview, content: content).first == .connection)
    }

    @Test("舊版主機服務不能查詢:沒有 ADE 區,照舊顯示")
    func outdatedHostKeepsTheOldRows() {
        let overview = Self.overview(.online, sources: Self.two)
        #expect(!HostHomeLayout.sections(for: overview, content: .all).contains(.ades))
        #expect(Self.rows(overview).first == .ade)
    }

    @Test("讀不到主機狀態時沒有 ADE 區")
    func noSectionWhenOffline() {
        var content = HostHomeContent.all
        content.ades = .loaded(Self.ades)
        let overview = Self.overview(.offline(message: "x", lastConnected: nil), sources: [])
        #expect(!HostHomeLayout.sections(for: overview, content: content).contains(.ades))
    }

    struct Expected: Sendable {
        var id = "orca"
        var state: ADEStatus.State
        var value: String
        var attention = false
        var headline: String
        var commands: [String?]
        var alreadyInstalled: [String?] = []
    }

    static let pair: [String?] = ["orca pair --mobile --address 127.0.0.1", nil, "purrdr orca connect", nil]

    @Test("各狀態的列尾文字、說明與指令", arguments: [
        Expected(state: .available, value: "Paired", headline: "Nimbus is paired with Purrdr.", commands: pair),
        Expected(state: .notRunning, value: "Not Running", attention: true, headline: "Nimbus isn’t running on this host.", commands: [nil]),
        Expected(state: .reconnectRequired, value: "Needs Pairing Again", attention: true, headline: "Nimbus needs to be paired again.", commands: pair),
        Expected(
            state: .unsupportedVersion, value: "Update Needed", attention: true,
            headline: "This version of Nimbus doesn’t work with Purrdr yet.", commands: [nil, "purrdr update --yes"]),
        Expected(state: .notPaired, value: "Not Paired", headline: "Nimbus is installed but not paired with Purrdr yet.", commands: pair),
        Expected(
            state: .notInstalled, value: "Not Installed", headline: "Nimbus isn’t installed on this host yet.",
            commands: ["https://github.com/stablyai/orca/releases/latest"], alreadyInstalled: pair),
        Expected(state: .unknown, value: "Unknown", headline: "Purrdr can’t tell how Nimbus is doing.", commands: [], alreadyInstalled: pair),
        Expected(id: "herdr", state: .available, value: "Paired", headline: "Nimbus is paired with Purrdr.", commands: ["herdr"]),
        Expected(
            id: "herdr", state: .notRunning, value: "Not Paired", attention: true, headline: "Nimbus isn’t running on this host.",
            commands: ["herdr"]),
        // 表裡沒有的識別碼只給文字,不拼指令。
        Expected(id: "orca;x", state: .available, value: "Paired", headline: "Nimbus is paired with Purrdr.", commands: []),
        Expected(id: "orca;x", state: .notPaired, value: "Not Paired", headline: "Nimbus is installed but not paired with Purrdr yet.", commands: [nil]),
        Expected(id: "Orca", state: .notInstalled, value: "Not Installed", headline: "Nimbus isn’t installed on this host yet.", commands: [nil], alreadyInstalled: [nil]),
    ])
    func guide(_ expected: Expected) {
        // 名稱照主機給的顯示,指令只看識別碼。
        let guide = ADEGuide(ADEStatus(id: expected.id, name: "Nimbus", state: expected.state), system: .macOS)

        #expect(guide.value == expected.value)
        #expect(guide.needsAttention == expected.attention)
        #expect(guide.headline == expected.headline)
        #expect(guide.steps.map(\.command) == expected.commands)
        #expect(guide.alreadyInstalledSteps.map(\.command) == expected.alreadyInstalled)
    }

    @Test("配對步驟提醒連結等同密碼")
    func pairingWarnsAboutTheLink() {
        let guide = ADEGuide(ADEStatus(id: "orca", name: "Orca", state: .notPaired))
        #expect(guide.steps.map(\.text) == [
            "On that host, open Orca. In Orca, open a new terminal, paste this line, then press Enter.",
            "Copy the link that appears. It works like a password, so don’t share it.",
            "In the same window, paste this line, then press Enter.",
            "Paste the link you copied, then press Enter. The link stays hidden while you paste.",
        ])
    }

    @Test("指令與說法跟著主機的作業系統", arguments: [
        (HostOperatingSystem.macOS, "orca", "Terminal"), (.windows, "orca", "PowerShell"), (.linux, "orca-ide", "Terminal"),
    ])
    func commandsFollowTheSystem(_ system: HostOperatingSystem, _ command: String, _ terminal: String) throws {
        let orca = ADEGuide(ADEStatus(id: "orca", name: "Orca", state: .notPaired), system: system)
        #expect(try orca.steps.element(at: 0).command == "\(command) pair --mobile --address 127.0.0.1")

        let herdr = ADEGuide(ADEStatus(id: "herdr", name: "herdr", state: .available), system: system)
        #expect(herdr.steps.map(\.text) == ["On that host, open \(terminal), paste this line, then press Enter."])
    }

    @Test("沒安裝只寫「沒有安裝」,不是提醒;裝了卻不能用才提醒", arguments: [
        (ADEStatus.State.notInstalled, false), (.notRunning, true), (.unknown, true), (.available, false),
    ])
    func herdrRowAttention(_ state: ADEStatus.State, _ attention: Bool) {
        let row = ADERowContent(
            ADEStatus(id: "herdr", name: "herdr", state: state), overview: Self.overview(.online, sources: []))
        #expect(row.needsAttention == attention)
    }

    @Test("狀態的說法看下一步要設定哪一個;都沒有時不點名任何一個", arguments: [
        ([ADEStatus.State.notInstalled, .notInstalled], "Connected · No Agent Tool Yet"),
        ([.notInstalled, .notPaired], "Connected · Cumulus Isn’t Connected Yet"),
        ([.notRunning, .notInstalled], "Connected · herdr Isn’t Running"),
    ])
    func statusTitle(_ states: [ADEStatus.State], _ title: String) throws {
        var overview = Self.overview(.herdrNotReady(.notInstalled), sources: [])
        if try states.element(at: 0) == .notRunning { overview.status = .herdrNotReady(.notRunning) }
        overview.reportedADEs = zip(["herdr", "orca"], states).map { id, state in
            ADEStatus(id: id, name: id == "herdr" ? "herdr" : "Cumulus", state: state)
        }
        #expect(HostStatusPresentation(overview).title == title)
    }

    @Test("herdr 還沒好或太舊時進代為安裝、啟動與更新的頁;其餘進自己的頁")
    func rowDestinations() throws {
        func route(_ ade: ADEStatus, _ status: HostOverview.Status) throws -> (SettingsRoute, String, HostOverview) {
            let overview = Self.overview(status, sources: [])
            let row = ADERowContent(ade, overview: overview)
            return (row.route, row.value, overview)
        }
        let herdr = { ADEStatus(id: "herdr", name: "herdr", state: $0) }

        let ready = try route(herdr(.available), .online)
        #expect(ready.0 == .ade(ready.2.host, "herdr"))
        for state in [ADEStatus.State.notInstalled, .notRunning, .unknown] {
            let row = try route(herdr(state), .online)
            guard case .host(let id) = row.2.host else { return #expect(Bool(false)) }
            #expect(row.0 == .herdrUpdate(id))
        }
        let old = try route(herdr(.available), .herdrTooOld(version: "0.9.0"))
        guard case .host(let id) = old.2.host else { return #expect(Bool(false)) }
        #expect(old.0 == .herdrUpdate(id))
        #expect(old.1 == "Update Needed")

        let orca = try route(ADEStatus(id: "orca", name: "Orca", state: .notInstalled), .herdrTooOld(version: "0.9.0"))
        #expect(orca.0 == .ade(orca.2.host, "orca"))
    }

    @Test("頁面以查到的為準;查不到時用主機清單帶的來源狀態")
    func pageContent() {
        let sources = [AgentSourceStatus(id: "orca", name: "Orca", state: .notRunning)]
        #expect(ADEStatusModel.Content.loaded(Self.ades).ade("orca", sources: sources)?.state == .notInstalled)
        #expect(ADEStatusModel.Content.unavailable.ade("orca", sources: sources)?.state == .notRunning)
        #expect(ADEStatusModel.Content.loaded([]).ade("orca", sources: sources) == nil)
        #expect(ADEStatusModel.Content.unavailable.ade("herdr", sources: sources) == nil)
    }

    @Test("讀得到主機時狀態是最新的:有事要做的頁面說會自己更新;讀不到時改說不是最新的", arguments: [
        (HostOverview.Status.online, true), (.readOnly, true), (.demo, true), (.herdrNotReady(.notInstalled), true),
        (.herdrTooOld(version: "0.9.0"), true), (.connecting, false), (.offline(message: "x", lastConnected: nil), false),
        (.needsPairing, false), (.needsReconfirmation, false),
    ])
    func freshness(_ status: HostOverview.Status, _ isCurrent: Bool) {
        let stale = "Purrdr can’t reach this host right now, so this may be out of date."
        let waiting = ADEStatus(id: "nimbus", name: "Nimbus", state: .notRunning)
        let paired = ADEStatus(id: "nimbus", name: "Nimbus", state: .available)

        #expect(Self.overview(status, sources: []).sourcesAreCurrent == isCurrent)
        #expect(ADEGuide(waiting, isCurrent: isCurrent).note == (isCurrent ? "This page updates by itself." : stale))
        #expect(ADEGuide(paired, isCurrent: isCurrent).note == (isCurrent ? nil : stale))
    }
}

/// 「＋」在這台主機不能新增聊天時,先說明原因與下一步(#1716)。
@MainActor
@Suite("新增聊天:這台主機不能新增時")
struct NewChatBlockerTests {
    static func ades(herdr: ADEStatus.State, orca: ADEStatus.State, herdrVersion: String? = nil) -> HostADEs {
        HostADEs(
            reported: [
                ADEStatus(id: "herdr", name: "herdr", state: herdr, version: herdrVersion),
                ADEStatus(id: "orca", name: "Cumulus", state: orca),
            ], link: .init())
    }

    struct Case: Sendable {
        var herdr: ADEStatus.State
        var orca: ADEStatus.State
        var version: String? = nil
        var title: String?
        var actions: [String] = []
    }

    nonisolated static let cases = [
        Case(herdr: .available, orca: .notInstalled, title: nil),
        Case(herdr: .notInstalled, orca: .available, title: "Start Chats on Your Host", actions: ["herdr"]),
        Case(herdr: .notInstalled, orca: .notInstalled, title: "Pick a Tool First", actions: ["herdr", "orca"]),
        Case(herdr: .notInstalled, orca: .notPaired, title: "Finish Setting Up Cumulus", actions: ["orca"]),
        Case(herdr: .notRunning, orca: .notInstalled, title: "Finish Setting Up herdr", actions: ["herdr"]),
        Case(herdr: .available, orca: .notInstalled, version: "0.9.0", title: "Update herdr First", actions: ["herdr"]),
    ]

    @Test("標題說原因,按鈕是下一步", arguments: cases)
    func explains(_ expected: Case) {
        let blocker = NewChatBlocker(Self.ades(herdr: expected.herdr, orca: expected.orca, herdrVersion: expected.version))
        #expect(blocker?.title == expected.title)
        #expect((blocker?.actions.map(\.id) ?? []) == expected.actions)
    }

    @Test("舊的查詢結果不擋人:主機離線或最近一次重讀失敗", arguments: [
        (HostOverview.Status.herdrNotReady(.notInstalled), false, true),
        (.herdrNotReady(.notInstalled), true, false),
        (.offline(message: "x", lastConnected: nil), false, false),
        (.connecting, false, false),
    ])
    func staleDoesNotBlock(_ status: HostOverview.Status, _ readFailed: Bool, _ blocks: Bool) {
        var overview = HostADEGuideTests.overview(status, sources: [])
        overview.reportedADEs = [ADEStatus(id: "herdr", name: "herdr", state: .notInstalled)]
        overview.adeReadFailed = readFailed
        #expect((NewChatBlocker(overview) != nil) == blocks)
    }

    @Test("清單還沒讀到:不下結論,也不擋")
    func unreadListConcludesNothing() {
        var overview = HostADEGuideTests.overview(.herdrNotReady(.notInstalled), sources: [])
        overview.adesAreKnown = false
        #expect(NewChatBlocker(overview) == nil)
        let text = HostNotReadyText(nil, reason: .notInstalled)
        #expect(text.title == "Connected")
        #expect(text.shortTitle == "Checking…")
    }

    @Test("提醒列與空白狀態的說法看下一步要設定哪一個")
    func notReadyText() {
        let linked = Self.ades(herdr: .notInstalled, orca: .notPaired).nextStep
        #expect(HostNotReadyText(linked, reason: .notInstalled).shortTitle == "Cumulus Isn’t Connected Yet")
        #expect(HostNotReadyText(linked, reason: .notInstalled).title == "Connected · Cumulus Isn’t Connected Yet")
        let none = Self.ades(herdr: .notInstalled, orca: .notInstalled).nextStep
        #expect(HostNotReadyText(none, reason: .notInstalled).shortTitle == "No Agent Tool Yet")
        let herdr = Self.ades(herdr: .notRunning, orca: .notInstalled).nextStep
        #expect(HostNotReadyText(herdr, reason: .notRunning).shortTitle == HerdrUnreadiness.notRunning.shortTitle)
    }

    @Test("下一步:herdr 到 herdr 頁,其他工具到它自己的頁")
    func routes() throws {
        let navigation = TopNavigationModel()
        let tools = Self.ades(herdr: .notInstalled, orca: .notPaired).tools
        let host = UUID()

        try navigation.openToolSetup(tools.element(at: 0), on: .host(host))
        #expect(navigation.pendingHerdrSetup == host)
        #expect(navigation.tab == .settings)

        try navigation.openToolSetup(tools.element(at: 1), on: .host(host))
        #expect(navigation.pendingADEPage == .init(host: .host(host), ade: "orca"))
    }

    @Test("工具清單還沒讀到、或要使用者選:開主機頁,不假設是 herdr")
    func unknownNextStepOpensHostPage() {
        let host = UUID()
        for next in [nil, Self.ades(herdr: .notInstalled, orca: .notInstalled).nextStep] {
            let navigation = TopNavigationModel()
            navigation.continueSetup(next, of: host)
            #expect(navigation.pendingSettingsHost == host)
            #expect(navigation.pendingHerdrSetup == nil)
        }
    }

    @Test("只有一個工具要設定:直接開它的頁")
    func singleNextStepOpensThatTool() {
        let host = UUID()
        let navigation = TopNavigationModel()
        navigation.continueSetup(Self.ades(herdr: .notInstalled, orca: .notPaired).nextStep, of: host)
        #expect(navigation.pendingADEPage == .init(host: .host(host), ade: "orca"))
    }
}
