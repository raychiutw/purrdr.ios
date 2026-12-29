#if os(macOS)
import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 主機名冊(#759):已存主機的清單、名稱、圖示與 Agent 設定,成員直接向它查,不經 `HostsModel`。
@MainActor
@Suite("主機名冊")
struct HostRosterTests {
    static let studio = HostAdaptersTests.sshHost

    static func roster(
        hosts: [HostConfiguration] = [studio], companions: [DemoCompanionHost] = []
    ) throws -> (roster: HostRoster, store: EphemeralHostStore) {
        let store = EphemeralHostStore(hosts: hosts)
        let roster = HostRoster(store: store, hostIcons: InMemoryHostIconStore(), companions: companions)
        try roster.reload()
        return (roster, store)
    }

    @Test("名稱:已存主機取設定的名稱,Demo 是「Demo」,找不到是空字串,示範主機取它自己的名稱")
    func nameOfEachKindOfHost() throws {
        let companion = DemoCompanionHost(id: UUID(), name: "Mini", icon: .default, channel: InertHostChannel())
        let (roster, _) = try Self.roster(companions: [companion])
        #expect(roster.name(of: .host(Self.studio.id)) == "Studio")
        #expect(roster.name(of: .demo) == String(localized: "Demo"))
        #expect(roster.name(of: .host(companion.id)) == "Mini")
        #expect(roster.name(of: .host(UUID())).isEmpty)
    }

    @Test("是不是已存主機:只認名冊上的主機,Demo 與示範主機不是")
    func isSavedHost() throws {
        let (roster, _) = try Self.roster()
        #expect(roster.isSaved(Self.studio.id))
        #expect(!roster.isSaved(UUID()))
    }

    @Test("啟用的 Agent:沒設定過沿用升級前的行為,Demo 全開,存了之後寫進儲存並反映在名冊")
    func enabledAgentsRoundTrip() throws {
        let (roster, store) = try Self.roster()
        #expect(roster.enabledAgents(on: .demo) == Set(HostAgentSettings.configurable))
        #expect(roster.enabledAgents(on: .host(Self.studio.id)) == HostAgentSettings.effective(nil))
        roster.setEnabledAgents([.codex], for: Self.studio.id)
        #expect(roster.enabledAgents(on: .host(Self.studio.id)) == [.codex])
        #expect(try store.loadHosts().first?.enabledAgents == [.codex])
        #expect(roster.hosts.first?.enabledAgents == [.codex])
    }

    @Test("存啟用的 Agent:不認得的主機忽略,內容沒變不重寫儲存")
    func setEnabledAgentsIgnoresUnknownAndUnchanged() throws {
        let (roster, store) = try Self.roster()
        roster.setEnabledAgents([.codex], for: UUID())
        #expect(try store.loadHosts().first?.enabledAgents == nil)
        roster.setEnabledAgents([.codex], for: Self.studio.id)
        try store.delete(Self.studio.id)
        roster.setEnabledAgents([.codex], for: Self.studio.id)
        #expect(try store.loadHosts().isEmpty, "內容沒變就不應再存回已刪的主機")
    }

    @Test("圖示:沒選過是預設,替主機選了就改用它,只有已存主機的改動算數")
    func iconChanges() throws {
        let (roster, _) = try Self.roster()
        #expect(roster.icon(for: Self.studio.id) == .default)
        let other = HostIcon.allCases.first { $0 != .default } ?? .default
        #expect(roster.setIcon(other, for: Self.studio.id) == (other != .default))
        #expect(roster.icon(for: Self.studio.id) == other)
        #expect(!roster.setIcon(.default, for: UUID()))
    }
}

/// 成員不再回頭問清單(#759):環境裡剩下的閉包只讀全 app 共用的設定,不查主機清單或連線。
@MainActor
@Suite("成員環境不回頭問清單")
struct HostMemberEnvironmentClosureTests {
    static let appWideSettings: Set<String> = [
        "haptics", "trafficMeter", "operationTimings", "diagnosticEvents", "reviewPrompt",
        "questionDrafts", "announce", "answerHoldSleep",
    ]

    @Test("環境的閉包欄位只剩全 app 設定;名稱、啟用 Agent、離線佇列等清單的事走名冊物件")
    func environmentHoldsNoListQueryClosures() {
        let closureFields = Mirror(reflecting: HostMemberEnvironment.inert).children.compactMap { child -> String? in
            "\(type(of: child.value))".contains("->") ? child.label : nil
        }
        #expect(Set(closureFields).isSubset(of: Self.appWideSettings), "多出的閉包欄位:\(closureFields)")
    }
}

/// 連線管理(#759):網路變化、前景與 adapter 分派從 `HostsModel` 搬出,行為不變。
@MainActor
@Suite("主機連線管理")
struct HostConnectionManagerTests {
    static func manager(list: MergedAgentListModel = MergedAgentListModel()) -> HostConnectionManager {
        HostConnectionManager(
            environment: HostAdaptersTests().environment(), demoChannel: InertHostChannel(), agentList: list, pushService: nil,
            diagnostics: .system(category: "test"))
    }

    @Test("連線方式分派:HTTPS 走主機服務 adapter,OpenSSH 走 SSH adapter")
    func dispatchesByConnectionMethod() {
        let manager = Self.manager()
        #expect(manager.adapter(for: HostAdaptersTests.httpsHost) is HTTPSHostAdapter)
        #expect(manager.adapter(for: HostAdaptersTests.sshHost) is SSHHostAdapter)
    }

    @Test("網路變化:第一次回報只記錄;同樣的簽章不重連;沒網路時列表立刻離線")
    func networkPathChangeRules() {
        let list = MergedAgentListModel()
        let manager = Self.manager(list: list)
        #expect(manager.networkPathChanged("satisfied wifi") == nil)
        #expect(manager.networkPathChanged("satisfied wifi") == nil)
        #expect(list.isNetworkAvailable)
        #expect(manager.networkPathChanged("unsatisfied") != nil)
        #expect(!list.isNetworkAvailable)
    }

    @Test("回前景:沒進過背景就不處理;背景很短不丟連線")
    func foregroundWithoutLongBackgroundDoesNothing() async {
        let manager = Self.manager()
        let now = Date()
        await manager.sceneDidBecomeActive(at: now)
        manager.sceneDidEnterBackground(at: now)
        await manager.sceneDidBecomeActive(at: now.addingTimeInterval(1))
    }
}
#endif
