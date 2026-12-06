#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrNotificationContent
import PurrdrTestSupport
import Testing

/// 即時動態與小工具的 model(#763):Agent 狀態進,一張內容出;開始、更新、結束、登出清除、不含標題與對話。
/// Seam:`LiveActivityModel` 的輸入是 Agent 列;控制器(ActivityKit)與小工具重載用替身。
@MainActor
final class FakeLiveActivityController: LiveActivityControlling {
    var applied: [LiveActivityContentState] = []
    var staleDates: [Date?] = []
    var endCount = 0
    var onToken: (@MainActor (String?) -> Void)?
    var hasActiveActivity = false
    var areActivitiesEnabled = true

    /// 仿真實控制器:已有活動就更新,沒有且系統允許才開一張(`requests` 數開了幾次)。
    var requests = 0
    func apply(_ content: LiveActivityContentState, staleDate: Date?) async {
        applied.append(content)
        staleDates.append(staleDate)
        if !hasActiveActivity, areActivitiesEnabled {
            requests += 1
            hasActiveActivity = true
        }
    }

    func end() async {
        endCount += 1
        hasActiveActivity = false
    }

    /// 使用者滑掉或系統結束。
    func dismissBySystem() { hasActiveActivity = false }
}

@MainActor
final class FakeWidgetReloader: WidgetReloading {
    var reloads = 0
    func reload() { reloads += 1 }
}

@MainActor
@Suite("即時動態 model")
struct LiveActivityModelTests {
    static let studio = HostSelection.host(UUID(uuidString: "11111111-1111-4111-8111-111111111111")!)
    let controller = FakeLiveActivityController()
    let snapshot = InMemoryLiveActivitySnapshot()
    let widgets = FakeWidgetReloader()
    let clock = Clock(now: 1_800_000_000)

    final class Clock {
        var now: Int
        init(now: Int) { self.now = now }
    }

    func model(tokens: @escaping @MainActor (String?) -> Void = { _ in }) -> LiveActivityModel {
        let clock = clock
        return LiveActivityModel(
            controller: controller, snapshot: snapshot, widgets: widgets, now: { clock.now }, activityTokenChanged: tokens)
    }

    static func agent(_ pane: String, _ status: AgentStatus, kind: String = "claude") -> LiveActivityAgent {
        LiveActivityAgent(paneID: pane, kind: kind, status: status, hostName: "書房", pairing: "k1")
    }

    @Test("狀態對應:工作中是執行中、需要你是等待中、完成是完成;閒置與未知不顯示")
    func mapsStatuses() async {
        let model = model()
        await model.update([
            Self.agent("p1", .working), Self.agent("p2", .blocked), Self.agent("p3", .done), Self.agent("p4", .idle), Self.agent("p5", .unknown),
        ])
        let content = controller.applied.last
        #expect(content?.rows.map(\.id) == ["p2", "p1", "p3"])
        #expect(content?.rows.map(\.state) == [.waiting, .running, .done])
        #expect(content?.needsYou == 1)
    }

    @Test("沒有 Agent 在忙:不開即時動態,小工具存空內容")
    func nothingToShowDoesNotStartActivity() async {
        let model = model()
        await model.update([Self.agent("p1", .idle)])
        #expect(controller.applied.isEmpty)
        #expect(snapshot.load()?.isEmpty == true)
    }

    @Test("狀態沒變時保留最初看到的時間(過期要從那時算);狀態一變就重新計時")
    func keepsFirstSeenTimeUntilStateChanges() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        let first = clock.now
        clock.now += 600
        await model.update([Self.agent("p1", .working)])
        #expect(controller.applied.last?.rows.first?.updatedAt == first)
        clock.now += 60
        await model.update([Self.agent("p1", .blocked)])
        #expect(controller.applied.last?.rows.first?.updatedAt == clock.now)
    }

    @Test("活動被滑掉後內容變化,會重新開一張(#988)")
    func reopensAfterDismissWhenContentChanges() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        #expect(controller.requests == 1)
        controller.dismissBySystem()
        await model.update([Self.agent("p1", .blocked)])
        #expect(controller.requests == 2)
        #expect(controller.hasActiveActivity)
    }

    @Test("活動被滑掉後內容沒變,不自動重開")
    func doesNotReopenWhenContentUnchanged() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        controller.dismissBySystem()
        await model.update([Self.agent("p1", .working)])
        #expect(controller.requests == 1)
        #expect(controller.applied.count == 1)
    }

    @Test("登出後的更新被忽略,不開活動")
    func shutdownDoesNotRequest() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        await model.shutdown()
        await model.update([Self.agent("p1", .blocked)])
        #expect(controller.requests == 1)
        #expect(controller.hasActiveActivity == false)
    }

    @Test("系統不允許時不 request;之後允許且內容變化才開")
    func doesNotRequestWhenDisabled() async {
        controller.areActivitiesEnabled = false
        let model = model()
        await model.update([Self.agent("p1", .working)])
        #expect(controller.requests == 0)
        #expect(controller.applied.isEmpty)
        controller.areActivitiesEnabled = true
        await model.update([Self.agent("p1", .blocked)])
        #expect(controller.requests == 1)
    }

    @Test("內容沒變不重複更新;變了才更新,小工具跟著重載")
    func updatesOnlyWhenContentChanges() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        await model.update([Self.agent("p1", .working)])
        #expect(controller.applied.count == 1)
        let reloadsBefore = widgets.reloads
        await model.update([Self.agent("p1", .working), Self.agent("p2", .blocked)])
        #expect(controller.applied.count == 2)
        #expect(widgets.reloads == reloadsBefore + 1)
    }

    @Test("全部結束後結束即時動態;下次又有 Agent 在忙再開")
    func endsWhenNoRowsLeft() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        await model.update([])
        #expect(controller.endCount == 1)
        await model.update([Self.agent("p1", .working)])
        #expect(controller.applied.count == 2)
    }

    @Test("過期的列不再顯示:執行中超過 2 小時後下次評估就拿掉並結束")
    func expiredRowsAreDropped() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        clock.now += 2 * 3600
        await model.update([Self.agent("p1", .working)])
        #expect(controller.endCount == 1)
        #expect(snapshot.load()?.isEmpty == true)
    }

    @Test("完成的列 15 分後拿掉,即使 Agent 一直是完成")
    func doneRowsExpireAfterFifteenMinutes() async {
        let model = model()
        await model.update([Self.agent("p1", .done), Self.agent("p2", .working)])
        clock.now += 15 * 60
        await model.update([Self.agent("p1", .done), Self.agent("p2", .working)])
        #expect(controller.applied.last?.rows.map(\.id) == ["p2"])
    }

    @Test("下一次要重新評估的時間:最早到期的列(app 據此排程,不靠輪詢)")
    func reportsNextEvaluationTime() async {
        let model = model()
        await model.update([Self.agent("p1", .done), Self.agent("p2", .working)])
        #expect(model.nextEvaluation == Date(timeIntervalSince1970: TimeInterval(clock.now + 15 * 60)))
        await model.update([])
        #expect(model.nextEvaluation == nil)
    }

    @Test("stale 時間給控制器:顯示中最早到期的列")
    func passesStaleDate() async {
        let model = model()
        await model.update([Self.agent("p1", .done)])
        #expect(controller.staleDates.last == Date(timeIntervalSince1970: TimeInterval(clock.now + 15 * 60)))
    }

    @Test("登出:結束即時動態、清掉小工具內容、通知小工具重載、活動權杖交回 nil")
    func shutdownClearsEverything() async {
        var tokens: [String?] = []
        let model = model(tokens: { tokens.append($0) })
        await model.update([Self.agent("p1", .working)])
        let reloads = widgets.reloads
        await model.shutdown()
        #expect(controller.endCount == 1)
        #expect(snapshot.load() == nil)
        #expect(widgets.reloads == reloads + 1)
        #expect(tokens == [nil])
        // 登出後不再顯示:再來的更新被忽略,直到重新啟用。
        await model.update([Self.agent("p1", .working)])
        #expect(snapshot.load() == nil)
        model.resume()
        await model.update([Self.agent("p1", .working)])
        #expect(snapshot.load()?.isEmpty == false)
    }

    @Test("控制器取得活動權杖時轉給對帳(推播同一輪註冊)")
    func forwardsActivityToken() {
        var tokens: [String?] = []
        let model = model(tokens: { tokens.append($0) })
        controller.onToken?("abcd")
        #expect(tokens == ["abcd"])
        withExtendedLifetime(model) {}
    }

    @Test("內容只有狀態:Agent 列的標題、workspace 不會出現在小工具內容裡")
    func rowMappingDropsTitleAndWorkspace() async throws {
        let row = AgentRow(
            host: Self.studio, paneID: "w1:p1", kind: "claude", title: "SECRET-TITLE", workspace: "SECRET-WORKSPACE", subtitle: "SECRET-SUBTITLE",
            preview: .none, time: nil, status: .blocked)
        let agent = try #require(LiveActivityAgent(row: row, hostName: "書房", pairing: "k1"))
        let model = model()
        await model.update([agent])
        let data = try JSONEncoder().encode(snapshot.load())
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("SECRET"))
        #expect(text.contains("w1:p1"))
    }

    @Test("沒有推播配對的主機也能顯示:配對欄位改用主機識別,點開時找得到")
    func unpairedHostUsesLocalIdentity() throws {
        let row = AgentRow(
            host: Self.studio, paneID: "w1:p1", kind: "claude", title: "t", subtitle: "s", preview: .none, time: nil, status: .working)
        let agent = try #require(LiveActivityAgent(row: row, hostName: "書房", pairing: nil))
        #expect(agent.pairing == LiveActivityRules.localPairing(hostID: "11111111-1111-4111-8111-111111111111"))
    }

    @Test("追蹤器的轉換:有推播配對的主機用配對雜湊,沒有的用 local:;Demo 主機略過;主機名稱帶上")
    func trackerMapsRowsWithPairings() throws {
        func row(_ host: HostSelection, _ pane: String) -> AgentRow {
            AgentRow(host: host, paneID: pane, kind: "claude", title: "SECRET", subtitle: "s", preview: .none, time: nil, status: .working)
        }
        let other = HostSelection.host(UUID(uuidString: "22222222-2222-4222-8222-222222222222")!)
        let agents = LiveActivityTracker.agents(
            rows: [row(Self.studio, "p1"), row(other, "p2"), row(.demo, "p3")],
            hostName: { $0 == Self.studio ? "書房" : nil },
            pairings: ["11111111-1111-4111-8111-111111111111": "keyhash1"])
        #expect(agents.map(\.paneID) == ["p1", "p2"])
        #expect(agents[0].pairing == "keyhash1")
        #expect(agents[0].hostName == "書房")
        #expect(agents[1].pairing == LiveActivityRules.localPairing(hostID: "22222222-2222-4222-8222-222222222222"))
        #expect(agents[1].hostName == nil)
    }

    @Test("小工具沒有 Agent 時的連結 purrdr://chats:只開聊天列表,收起 sheet")
    func overviewLinkOpensChats() {
        let navigation = TopNavigationModel()
        navigation.tab = .settings
        navigation.sheet = .plus
        #expect(navigation.open(LiveActivityLink.overviewURL))
        #expect(navigation.tab == .chats)
        #expect(navigation.sheet == nil)
    }

    @Test("即時動態的連結(purrdr://activity)由推播路由處理,導覽模型本身不認得它")
    func activityLinkIsHandledByPushRoute() {
        let link = LiveActivityLink(pairing: "k1", agentID: "w1:p1", approvalId: "ap1")
        #expect(TopNavigationModel().open(link.url) == false)
        #expect(LiveActivityLink(url: link.url)?.pushRoute == PushRoute(keyHash: "k1", paneID: "w1:p1"))
    }

    @Test("Demo 主機不進即時動態與小工具")
    func demoHostIsExcluded() {
        let row = AgentRow(
            host: .demo, paneID: "w1:p1", kind: "claude", title: "t", subtitle: "s", preview: .none, time: nil, status: .working)
        #expect(LiveActivityAgent(row: row, hostName: "Demo", pairing: nil) == nil)
    }
}
#endif
