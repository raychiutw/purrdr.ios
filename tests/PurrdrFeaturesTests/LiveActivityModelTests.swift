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

    /// 下一次 `apply` 要回報的結果(預設有一張還在)。
    var nextResult: LiveActivityApplyResult = .running

    func apply(_ content: LiveActivityContentState, staleDate: Date?) async -> LiveActivityApplyResult {
        applied.append(content)
        staleDates.append(staleDate)
        hasLiveActivity = nextResult == .running
        return nextResult
    }

    func end() async { endCount += 1 }

    /// 系統設定有沒有允許(測試改它模擬使用者到 iPhone 設定關掉)。
    var areActivitiesEnabled = true
    /// 鎖定畫面上有沒有一張還在的(`apply` 回 `.running` 時為真;測試改它模擬滑掉)。
    var hasLiveActivity = false
    var onActivityEnded: (@MainActor () -> Void)?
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

    @Test("apply 回報活動已不在(被滑掉或系統不允許),之後全部結束時不再呼叫 end(#988)")
    func notRunningResultResetsRunningFlag() async {
        let model = model()
        controller.nextResult = .notRunning
        await model.update([Self.agent("p1", .working)])
        await model.update([])
        #expect(controller.endCount == 0)
    }

    @Test("apply 回報還在,全部結束時才呼叫 end")
    func runningResultKeepsRunningFlag() async {
        let model = model()
        await model.update([Self.agent("p1", .working)])
        await model.update([])
        #expect(controller.endCount == 1)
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

    @Test("內容沒有對話內容:Agent 列的標題、副標題、預覽不會出現在小工具內容裡;Workspace 與 Tab 名稱(使用者取的)有帶")
    func rowMappingDropsTitleButKeepsNames() async throws {
        let row = AgentRow(
            host: Self.studio, paneID: "w1:p1", kind: "claude", title: "SECRET-TITLE", workspace: "ledger", subtitle: "SECRET-SUBTITLE",
            preview: .message("SECRET-PREVIEW", fromYou: false), time: nil, status: .blocked, tabName: "修 bug")
        let agent = try #require(LiveActivityAgent(row: row, hostName: "書房", pairing: "k1"))
        let model = model()
        await model.update([agent])
        let data = try JSONEncoder().encode(snapshot.load())
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("SECRET"))
        #expect(text.contains("w1:p1"))
        let saved = try #require(snapshot.load()?.rows.first)
        #expect(saved.workspace == "ledger" && saved.tab == "修 bug")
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
        #expect(try agents.element(at: 0).pairing == "keyhash1")
        #expect(try agents.element(at: 0).hostName == "書房")
        #expect(try agents.element(at: 1).pairing == LiveActivityRules.localPairing(hostID: "22222222-2222-4222-8222-222222222222"))
        #expect(try agents.element(at: 1).hostName == nil)
    }

    @Test("小工具沒有 Agent 時的連結 purrdr://chats:只開聊天列表,收起 sheet")
    func overviewLinkOpensChats() {
        let navigation = TopNavigationModel()
        navigation.tab = .settings
        navigation.sheet = .welcome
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
