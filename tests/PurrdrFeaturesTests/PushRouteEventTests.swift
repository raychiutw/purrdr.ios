import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 點推播通知的路由(#707):依根層 `event`／`status` 分流。
@MainActor
@Suite("推播點擊路由")
struct PushRouteEventTests {
    static let paired = "abc"

    func makeModel(deviceApprovals: (@MainActor (UUID) -> DeviceApprovalsModel?)? = nil) -> (HostsModel, InMemoryPushPairingStore) {
        let store = MemoryHostStore()
        store.hosts = [HostsModelTests.studio]
        let pairings = InMemoryPushPairingStore()
        pairings.setKeyHash(Self.paired, forHost: HostsModelTests.studio.id.uuidString)
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), deviceApprovalModels: deviceApprovals, makeChannel: ChannelFactory().make)
        model.load()
        return (model, pairings)
    }

    @Test("長時間工作完成:有 pane、沒有 event,開聊天")
    func longWorkDoneOpensChat() {
        let (model, pairings) = makeModel()
        let userInfo: [AnyHashable: Any] = ["pairing": Self.paired, "pane": "w1:p1"]
        let route = PushRoute(userInfo: userInfo)!
        #expect(model.open(route, pairings: pairings) == .chat(ChatRoute(host: .host(HostsModelTests.studio.id), paneID: "w1:p1")))
    }

    @Test("點推播開聊天(#1229):開到另一台主機的聊天,選取中主機與目前主機都不變")
    func chatNotificationKeepsCurrentHost() {
        let other = HostConfiguration(
            name: "Build", endpoint: SSHEndpoint(host: "build-box", username: "demo"),
            herdr: HerdrInstallation(session: "work"), operatingSystem: .macOS, hostKeyPin: HostsModelTests.pin)
        let store = MemoryHostStore()
        store.hosts = [HostsModelTests.studio, other]
        let pairings = InMemoryPushPairingStore()
        pairings.setKeyHash("other-hash", forHost: other.id.uuidString)
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        model.agentList.currentHost = .host(HostsModelTests.studio.id)
        let selectionBefore = model.selection
        let navigation = TopNavigationModel()
        let route = PushRoute(userInfo: ["pairing": "other-hash", "pane": "w1:p1"])!

        let destination = model.open(route, pairings: pairings)
        navigation.openPushDestination(destination)

        #expect(destination == .chat(ChatRoute(host: .host(other.id), paneID: "w1:p1")))
        #expect(navigation.selectedChat == ChatRoute(host: .host(other.id), paneID: "w1:p1"))
        #expect(model.agentList.currentHost == .host(HostsModelTests.studio.id), "目前主機不因點推播而改變")
        #expect(model.selection == selectionBefore, "選取中主機不因點推播而改變")
    }

    @Test("預約送出被暫停:根層 status=queue_paused 帶 pane,開聊天")
    func queuePausedOpensChat() {
        let (model, pairings) = makeModel()
        let userInfo: [AnyHashable: Any] = ["pairing": Self.paired, "pane": "w1:p1", "status": "queue_paused"]
        let route = PushRoute(userInfo: userInfo)!
        #expect(model.open(route, pairings: pairings) == .chat(ChatRoute(host: .host(HostsModelTests.studio.id), paneID: "w1:p1")))
    }

    @Test("方案用量快用完(#794):開所有主機用量頁;配對不認得時退到選取中的已存主機也開用量頁")
    func usageAlertOpensHostPage() {
        let (model, pairings) = makeModel()
        let userInfo: [AnyHashable: Any] = ["pairing": Self.paired, "event": "usage_alert", "agent": "claude", "threshold": 80]
        let route = PushRoute(userInfo: userInfo)!
        #expect(route.agent == "claude")
        #expect(model.open(route, pairings: pairings) == .allUsage)
        // 配對不認得:選取中主機是已存主機時照樣開用量頁,否則只開 app。
        #expect(model.open(route, pairings: InMemoryPushPairingStore()) == (model.selection == .host(HostsModelTests.studio.id) ? .allUsage : nil))
    }

    @Test("方案用量快用完:Agent 缺少時照樣開用量頁")
    func usageAlertWithoutAgent() {
        let (model, pairings) = makeModel()
        #expect(model.open(PushRoute(keyHash: Self.paired, paneID: nil, event: "usage_alert"), pairings: pairings) == .allUsage)
    }

    @Test("主機離線與已恢復:開那台主機的主機頁", arguments: ["host_offline", "host_recovered"])
    func hostEventsOpenHostPage(event: String) {
        let (model, pairings) = makeModel()
        let route = PushRoute(keyHash: Self.paired, paneID: nil, event: event)
        #expect(model.open(route, pairings: pairings) == .hostPage(HostsModelTests.studio.id))
    }

    @Test("主機離線:配對已不認得(主機已移除)不開任何畫面")
    func hostOfflineUnknownPairing() {
        let (model, _) = makeModel()
        let route = PushRoute(keyHash: "nope", paneID: nil, event: "host_offline")
        #expect(model.open(route, pairings: InMemoryPushPairingStore()) == nil)
    }

    // MARK: - 新裝置核准(#1016)

    struct StubApprovalHost: DeviceApprovalHosting {
        var features = ["device_approval"]
        var readOnly = false
        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { feature.isAdvertised(in: features) }
        func isReadOnlyDevice() async throws -> Bool { readOnly }
        func subscribeToDeviceApprovals() async throws -> AsyncThrowingStream<DeviceApprovalUpdate, any Error> {
            AsyncThrowingStream { $0.finish() }
        }
        func answerDeviceApproval(id: String, approve: Bool, verificationCode: String?) async throws -> HostServiceProtocol.DeviceApprovalStatus {
            .approved
        }
    }

    /// 讀完能力與唯讀的核准 model。
    func loadedApprovals(_ host: StubApprovalHost) async -> DeviceApprovalsModel {
        let model = DeviceApprovalsModel(host: host)
        await model.observe()
        return model
    }

    func makeModel(approvals: DeviceApprovalsModel?, hosts: [HostConfiguration]? = nil) -> (HostsModel, InMemoryPushPairingStore) {
        return makeModel(deviceApprovals: { _ in approvals })
    }

    static let approvalRoute = PushRoute(keyHash: paired, paneID: nil, event: "device_approval")

    @Test("新裝置核准:能核准的裝置,依配對開被點的那台主機")
    func deviceApprovalOpensApproval() async {
        let approvals = await loadedApprovals(StubApprovalHost())
        let (model, pairings) = makeModel(approvals: approvals)
        #expect(model.open(Self.approvalRoute, pairings: pairings) == .deviceApproval(HostsModelTests.studio.id))
    }

    @Test("新裝置核准:唯讀裝置只開 app")
    func deviceApprovalReadOnlyOnlyOpensApp() async {
        let approvals = await loadedApprovals(StubApprovalHost(readOnly: true))
        let (model, pairings) = makeModel(approvals: approvals)
        #expect(model.open(Self.approvalRoute, pairings: pairings) == nil)
    }

    @Test("新裝置核准:主機服務不支援只開 app")
    func deviceApprovalUnsupportedOnlyOpensApp() async {
        let approvals = await loadedApprovals(StubApprovalHost(features: []))
        let (model, pairings) = makeModel(approvals: approvals)
        #expect(model.open(Self.approvalRoute, pairings: pairings) == nil)
    }

    @Test("新裝置核准:能力與唯讀還沒讀完(冷啟動)只開 app,不搶在讀完前切畫面")
    func deviceApprovalUnknownOnlyOpensApp() {
        let (model, pairings) = makeModel(approvals: DeviceApprovalsModel(host: StubApprovalHost()))
        #expect(model.open(Self.approvalRoute, pairings: pairings) == nil)
    }

    @Test("新裝置核准:配對不認得,選取中是已存主機就退到它")
    func deviceApprovalUnknownPairingFallsBackToSelectedHost() async {
        let approvals = await loadedApprovals(StubApprovalHost())
        let (model, _) = makeModel(approvals: approvals)
        model.select(.host(HostsModelTests.studio.id))
        #expect(model.selection == .host(HostsModelTests.studio.id))
        let route = PushRoute(keyHash: "nope", paneID: nil, event: "device_approval")
        #expect(model.open(route, pairings: InMemoryPushPairingStore()) == .deviceApproval(HostsModelTests.studio.id))
    }

    @Test("新裝置核准:配對不認得,選取中不是已存主機只開 app")
    func deviceApprovalUnknownPairingWithoutSelectedHost() async {
        let approvals = await loadedApprovals(StubApprovalHost())
        let (model, _) = makeModel(approvals: approvals)
        model.select(.demo)
        #expect(model.selection != .host(HostsModelTests.studio.id))
        let route = PushRoute(keyHash: "nope", paneID: nil, event: "device_approval")
        #expect(model.open(route, pairings: InMemoryPushPairingStore()) == nil)
    }

    @Test("新裝置核准:沒有任何已存主機只開 app")
    func deviceApprovalNoSavedHosts() async {
        let approvals = await loadedApprovals(StubApprovalHost())
        let model = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), deviceApprovalModels: { _ in approvals },
            makeChannel: ChannelFactory().make)
        model.load()
        let route = PushRoute(keyHash: "nope", paneID: nil, event: "device_approval")
        #expect(model.open(route, pairings: InMemoryPushPairingStore()) == nil)
    }

    @Test("不認得的 event 行為不變:只開 app")
    func unknownEventStillOnlyOpensApp() {
        let (model, pairings) = makeModel()
        #expect(model.open(PushRoute(keyHash: Self.paired, paneID: nil, event: "device_approval_v2"), pairings: pairings) == nil)
    }

    @Test("每日上限:開帳號頁(今日上限在帳號頁,ADR-0028)")
    func dailyLimit() {
        let (model, pairings) = makeModel()
        #expect(model.open(PushRoute(keyHash: Self.paired, paneID: nil, event: "daily_limit_reached"), pairings: pairings) == .accountNotifications)
    }

    @Test("主機服務通知(host_service 開頭):開主機服務子頁", arguments: ["host_service_updated", "host_service_update_available"])
    func hostServiceOpensHostServicePage(event: String) {
        let (model, pairings) = makeModel()
        #expect(model.open(PushRoute(keyHash: Self.paired, paneID: nil, event: event), pairings: pairings) == .hostService(HostsModelTests.studio.id))
    }

    @Test("未知 event:只開 app,不開任何畫面(有 pane 也一樣)")
    func unknownEvent() {
        let (model, pairings) = makeModel()
        #expect(model.open(PushRoute(keyHash: Self.paired, paneID: nil, event: "something_new"), pairings: pairings) == nil)
        #expect(model.open(PushRoute(keyHash: Self.paired, paneID: "w1:p1", event: "something_new"), pairings: pairings) == nil)
    }

    @Test("測試通知:只開 app")
    func testEvent() {
        let (model, pairings) = makeModel()
        #expect(model.open(PushRoute(keyHash: Self.paired, paneID: nil, event: "test"), pairings: pairings) == nil)
    }
}
