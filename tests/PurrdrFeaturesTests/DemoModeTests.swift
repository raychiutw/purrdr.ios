import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Demo 模式(#741):全域的開／關。開啟時只有範例主機(含示範主機),真實主機全部隱藏、不連線、不註冊推播、不同步;
/// 結束後真實主機回來;app 重新啟動一律回到非 Demo。
@MainActor
@Suite("Demo 模式")
struct DemoModeTests {
    static let studio = HostsModelTests.studio
    static let https = HostsModelTests.httpsStudio
    static let companionID = UUID(uuidString: "DE300000-0000-4000-8000-000000000001")!

    static func model(
        saved: [HostConfiguration] = [], selection: HostSelection? = nil, currentHost: HostSelection? = nil,
        selectionStore: InMemoryHostSelectionStore? = nil, currentHostStore: InMemoryCurrentHostStore? = nil
    ) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = saved
        let companion = DemoCompanionHost(id: companionID, name: "Studio Mac", icon: .macMini, channel: InertHostChannel())
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), demoCompanions: [companion],
            selectionStore: selectionStore ?? InMemoryHostSelectionStore(selection),
            currentHost: currentHostStore ?? InMemoryCurrentHostStore(currentHost), makeChannel: ChannelFactory().make)
        model.load()
        return model
    }

    /// 所有出現「主機」的選單與列表,收成一組 id。
    static func visibleHosts(_ model: HostsModel) -> Set<HostSelection> {
        var ids = Set<HostSelection>()
        ids.formUnion(model.screens.selectedHostPicker().options.map(\.id))
        ids.formUnion(model.screens.newChatHostPicker().options.map(\.id))
        ids.formUnion(model.screens.planUsage().hosts.map(\.id))
        ids.formUnion(model.screens.dataUsage().hosts.map(\.id))
        ids.formUnion(model.screens.hostPicker(for: .files).options.map(\.id))
        ids.formUnion(model.hostPushes.map(\.host))
        ids.formUnion(model.listedHostIDs.map { .host($0) })
        return ids
    }

    @Test("啟動預設不在 Demo 模式,即使沒有任何主機也不自動出現範例主機")
    func startsOutsideDemoMode() {
        let withHosts = Self.model(saved: [Self.studio])
        #expect(!withHosts.isDemoMode)
        #expect(!Self.visibleHosts(withHosts).contains(.demo))

        let empty = Self.model()
        #expect(!empty.isDemoMode)
        #expect(empty.hasNoHostToShow)
        #expect(empty.listedHostIDs.isEmpty)
        #expect(!Self.visibleHosts(empty).contains(.demo))
    }

    @Test("Demo 模式中真實主機不在任何列表與選單,只有範例主機(含示範主機)")
    func demoModeHidesRealHosts() {
        let model = Self.model(saved: [Self.studio, Self.https])
        let real: Set<HostSelection> = [.host(Self.studio.id), .host(Self.https.id)]
        #expect(!Self.visibleHosts(model).isDisjoint(with: real))

        model.enterDemoMode()

        let visible = Self.visibleHosts(model)
        #expect(model.isDemoMode)
        #expect(visible.isDisjoint(with: real))
        #expect(visible.contains(.demo))
        #expect(model.listedHostIDs == [Self.companionID])
        #expect(model.selection == .demo)
        #expect(model.agentList.list(for: .host(Self.studio.id)) == nil)
        #expect(model.agentList.list(for: .host(Self.companionID)) != nil)
        #expect(!model.hasNoHostToShow)
    }

    @Test("結束 Demo 模式:真實主機回來,範例主機收起來,選取回到進入前的那台")
    func exitingBringsRealHostsBack() {
        let selections = InMemoryHostSelectionStore(.host(Self.https.id))
        let model = Self.model(saved: [Self.studio, Self.https], selectionStore: selections)
        #expect(model.selection == .host(Self.https.id))
        model.enterDemoMode()

        _ = model.exitDemoMode()

        let visible = Self.visibleHosts(model)
        #expect(!model.isDemoMode)
        #expect(visible == [.host(Self.studio.id), .host(Self.https.id)])
        #expect(model.selection == .host(Self.https.id))
        #expect(model.agentList.list(for: .host(Self.studio.id)) != nil)
        #expect(model.agentList.list(for: .host(Self.companionID)) == nil)
    }

    @Test("結束後的落點:有已存主機回聊天列表,沒有回首次導覽頁")
    func exitDestination() {
        let withHosts = Self.model(saved: [Self.studio])
        withHosts.enterDemoMode()
        #expect(withHosts.exitDemoMode() == .chats)

        let empty = Self.model()
        empty.enterDemoMode()
        #expect(empty.exitDemoMode() == .welcome)
        #expect(empty.hasNoHostToShow)
    }

    @Test("Demo 模式中換主機、換目前主機都不覆蓋本機存的選取;結束後還原")
    func demoModeDoesNotPersistSelection() {
        let selections = InMemoryHostSelectionStore(.host(Self.studio.id))
        let currents = InMemoryCurrentHostStore(.host(Self.studio.id))
        let model = Self.model(saved: [Self.studio, Self.https], selectionStore: selections, currentHostStore: currents)
        #expect(model.agentList.currentHost == .host(Self.studio.id))

        model.enterDemoMode()
        model.select(.demo)
        model.agentList.currentHost = .host(Self.companionID)

        #expect(selections.load() == .host(Self.studio.id))
        #expect(currents.load() == .host(Self.studio.id))

        _ = model.exitDemoMode()

        #expect(model.selection == .host(Self.studio.id))
        #expect(model.agentList.currentHost == .host(Self.studio.id))
        #expect(currents.load() == .host(Self.studio.id))
    }

    @Test("Demo 模式中新增自己的主機:結束 Demo 模式,新主機立刻出現並被選取")
    func savingAHostEndsDemoMode() {
        let store = MemoryHostStore()
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        model.enterDemoMode()

        store.hosts = [Self.studio]
        model.didSave(Self.studio)

        #expect(!model.isDemoMode)
        #expect(model.selection == .host(Self.studio.id))
        #expect(model.hostPushes.map(\.host) == [.host(Self.studio.id)])
        #expect(Self.visibleHosts(model) == [.host(Self.studio.id)])
    }

    @Test("重複開啟不丟掉進入前的選取")
    func enteringTwiceKeepsOriginalSelection() {
        let model = Self.model(saved: [Self.studio, Self.https], selection: .host(Self.https.id))
        model.enterDemoMode()
        model.enterDemoMode()

        _ = model.exitDemoMode()

        #expect(model.selection == .host(Self.https.id))
    }
}

extension HostSyncModelTests {
    @Test("Demo 模式中不同步主機;結束後恢復")
    func demoModeSkipsHostSync() async throws {
        try subscribe()
        syncStore.isEnabled = true
        backend.on("POST", Self.path, .json(200, Self.snapshot()))
        let (sync, hosts) = makeModels()

        hosts.enterDemoMode()
        await sync.sync()
        #expect(backend.requests(to: Self.path).isEmpty)

        _ = hosts.exitDemoMode()
        await sync.sync()
        #expect(backend.requests(to: Self.path).count == 1)
    }
}

extension PushHostProfileSyncTests {
    @Test("Demo 模式中不註冊推播、不補傳主機名稱;結束後恢復")
    func demoModeSkipsPushRegistration() async {
        backendHas(name: nil)
        backend.on("PATCH", Self.patchPath, Self.patched)
        let service = service()
        let model = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), push: service, makeChannel: ChannelFactory().make)
        model.load()
        service.updateHostProfiles(["studio": Self.studio])

        model.enterDemoMode()
        await model.refreshPushRegistrations()
        #expect(backend.requests(to: "/v1/members/me/push-devices").isEmpty)
        #expect(backend.requests(to: Self.patchPath).isEmpty)

        _ = model.exitDemoMode()
        await model.refreshPushRegistrations()
        #expect(!backend.requests(to: "/v1/members/me/push-devices").isEmpty)
    }
}
