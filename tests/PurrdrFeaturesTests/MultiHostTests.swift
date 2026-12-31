import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 依端點位址給每台主機各自的假主機(建立順序不影響)。
@MainActor
final class ChannelsByAddress {
    var hosts: [String: FakeHost]
    private(set) var made: [String] = []

    init(_ hosts: [String: FakeHost]) { self.hosts = hosts }

    func make(_ endpoint: SSHEndpoint, _ pin: HostKeyFingerprint?, _ credential: @escaping SSHCredentialProvider) -> any HostChannel {
        made.append(endpoint.host)
        return hosts[endpoint.host] ?? FakeHost()
    }
}

/// 依端點位址給每台 SSH 主機各自的主機服務替身連線(#754:列表、事件與狀態經橋接走主機服務，不經通道讀 herdr)。
/// 通道本身是空的假主機;沒指定的主機給一條沒有任何 stub 的連線(用到就失敗)。
@MainActor
final class BridgesByAddress {
    var services: [String: any HostConnection]
    private(set) var made: [String] = []

    init(_ services: [String: any HostConnection]) { self.services = services }

    func make(_ endpoint: SSHEndpoint, _ pin: HostKeyFingerprint?, _ credential: @escaping SSHCredentialProvider) -> any HostChannel {
        made.append(endpoint.host)
        return FakeHost()
    }

    func access() -> HostServiceAccess {
        HostServiceAccess.ungated(makeBridgeConnection: { [self] target, _ in
            services[target.settings.endpoint.host] ?? InMemoryHostService.unreachable().connection()
        })
    }
}

/// 多主機合併成同一個 Agent 列表(#39、#37 故事 1–6):每台主機各自連線、各自訂閱、各自錯誤;
/// 釘選、靜音、草稿、對話快取與列的身分都帶主機身分，兩台主機有相同 pane id、session 時不互相干擾。
@MainActor
@Suite("多主機合併列表")
struct MultiHostTests {
    static let pin = HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww")!
    static let studio = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio", username: "demo"), operatingSystem: .macOS, hostKeyPin: pin)
    static let lab = HostConfiguration(
        name: "Lab", endpoint: SSHEndpoint(host: "lab", username: "demo"), operatingSystem: .linux, hostKeyPin: pin)
    /// 錄製 snapshot 裡的 session(兩台主機都回同一份錄製，所以 pane id 與 session 都相同)。
    static let sessionA = "00000000-0000-0000-0000-000000000002"
    static let timedOut = "The host didn’t answer in time. Make sure it’s awake and Tailscale is on for both devices."

    static func model(
        _ channels: BridgesByAddress, preferences: any HostChatPreferencesStore = InMemoryHostChatPreferencesStore(),
        icons: any HostIconStore = InMemoryHostIconStore()
    ) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [studio, lab]
        return HostsModel(
            store: store, demoChannel: InertHostChannel(), preferences: preferences, hostIcons: icons, hostService: channels.access(),
            makeChannel: channels.make)
    }

    static func healthy() async -> any HostConnection {
        await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
    }

    static func unreachable() async -> FakeHostConnection {
        let service = FakeHostConnection()
        await service.stub(.snapshot, failure: SSHConnectionError.timedOut)
        return service
    }

    static func rows(_ model: HostsModel) -> [AgentRow] {
        model.agentList.sections.flatMap(\.rows)
    }

    @Test("所有主機的 Agent 在同一個列表;不同主機的同一個 pane id 各自一列，非選取中主機的副標開頭是主機名")
    func mergesHostsWithSamePaneIDs() async {
        let channels = BridgesByAddress(["studio": await Self.healthy(), "lab": await Self.healthy()])
        let model = Self.model(channels)
        model.load()
        model.select(.host(Self.studio.id))

        await model.agentList.load()

        let rows = Self.rows(model)
        #expect(rows.count == 6)
        #expect(Set(rows.map(\.id)).count == 6, "不同主機的同一個 pane id 撞在一起")
        let studioRows = rows.filter { $0.host == .host(Self.studio.id) }
        let labRows = rows.filter { $0.host == .host(Self.lab.id) }
        #expect(studioRows.map(\.paneID).sorted() == ["w1:p6", "w1:pA", "w1:pB"])
        #expect(labRows.map(\.paneID).sorted() == ["w1:p6", "w1:pA", "w1:pB"])
        #expect(labRows.allSatisfy { $0.subtitle.hasPrefix("Lab · ") && $0.hostLabel?.name == "Lab" })
        #expect(studioRows.allSatisfy { !$0.subtitle.hasPrefix("Studio") && $0.hostLabel == nil })
        // 選取中主機的列在前。
        #expect(model.agentList.sections.first?.rows.first?.host == .host(Self.studio.id))
    }

    @Test("換選取中主機：不重新連線，只改排序與哪台標示主機名")
    func changingSelectionKeepsConnections() async {
        let channels = BridgesByAddress(["studio": await Self.healthy(), "lab": await Self.healthy()])
        let model = Self.model(channels)
        model.load()
        await model.agentList.load()

        model.select(.host(Self.studio.id))
        model.select(.host(Self.lab.id))

        #expect(channels.made.sorted() == ["lab", "studio"], "換選取中主機不該重建連線")
        let rows = Self.rows(model)
        #expect(rows.count == 6, "換選取中主機後列不見了")
        #expect(rows.filter { $0.host == .host(Self.studio.id) }.allSatisfy { $0.subtitle.hasPrefix("Studio · ") })
        #expect(rows.filter { $0.host == .host(Self.lab.id) }.allSatisfy { $0.hostLabel == nil })
    }

    @Test("一台主機連不上不影響其他台：其他台的列照常顯示，列表下方是「主機名：原因」")
    func unreachableHostDoesNotAffectOthers() async {
        let lab = await Self.unreachable()
        let channels = BridgesByAddress(["studio": await Self.healthy(), "lab": lab])
        let model = Self.model(channels)
        model.load()
        model.select(.host(Self.studio.id))

        await model.agentList.load()

        #expect(Self.rows(model).count == 3)
        #expect(Self.rows(model).allSatisfy { $0.host == .host(Self.studio.id) })
        #expect(model.agentList.failures == [HostFailure(host: .host(Self.lab.id), name: "Lab", message: Self.timedOut)])
        #expect(model.agentList.failures.first?.text == "Lab: \(Self.timedOut)")
        #expect(model.agentList.content(in: .chats) == .list)
    }

    @Test("選取中主機連不上、但其他台有列時，不佔滿畫面：列照常顯示，錯誤在列表下方")
    func selectedHostErrorStaysBelowOtherHostsRows() async {
        let lab = await Self.unreachable()
        let model = Self.model(BridgesByAddress(["studio": await Self.healthy(), "lab": lab]))
        model.load()
        model.select(.host(Self.lab.id))

        await model.agentList.load()

        #expect(model.agentList.content(in: .chats) == .list)
        #expect(Self.rows(model).count == 3)
        #expect(model.agentList.failures.map(\.name) == ["Lab"])
    }

    @Test("選取中主機連不上、其他台讀到但沒有列時，錯誤留在列表的那台主機一行，不佔滿畫面(#221)")
    func selectedHostErrorStaysInItsRowWhenNothingToShow() async {
        let lab = await Self.unreachable()
        let studio = FakeHostConnection()
        await studio.expect(.snapshot, wire: Fixtures.modifiedLine("session.snapshot.ndjson") {
            SnapshotEdit.removeAgent("w1:pA", in: &$0)
            SnapshotEdit.removeAgent("w1:pB", in: &$0)
            SnapshotEdit.removeAgent("w1:p6", in: &$0)
        })
        let model = Self.model(BridgesByAddress(["studio": studio, "lab": lab]))
        model.load()
        model.select(.host(Self.lab.id))

        await model.agentList.load()

        #expect(model.agentList.content(in: .chats) == .list)
        #expect(model.agentList.failures.map(\.name) == ["Lab"])
    }

    @Test("即時更新：一台主機一直連不上(退避中)時，另一台照常讀取並訂閱")
    func liveUpdatesAreIndependentPerHost() async throws {
        let lab = await Self.unreachable()
        let studio = FakeHostConnection()
        await studio.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await studio.expectSubscription()
        await studio.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        let model = Self.model(BridgesByAddress(["studio": studio, "lab": lab]))
        model.load()

        let task = Task { await model.agentList.run() }
        defer { task.cancel() }

        try await waitUntil { await studio.unmetExpectations.isEmpty }
        try await waitUntil { await MainActor.run { !model.agentList.failures.isEmpty } }
        #expect(Self.rows(model).count == 3)
        #expect(model.agentList.failures.map(\.name) == ["Lab"])
    }

    @Test("釘選與靜音以主機分開：兩台主機有相同 session 時，釘選、靜音一台不影響另一台;重新啟動後仍在")
    func preferencesAreScopedByHost() {
        let defaults = UserDefaults(suiteName: "MultiHostTests.preferences.\(UUID())")!
        let channels = BridgesByAddress([:])
        let model = Self.model(channels, preferences: UserDefaultsHostChatPreferencesStore(defaults: defaults))
        model.load()
        let studioActions = model.agentList.actions(for: .host(Self.studio.id))
        let labActions = model.agentList.actions(for: .host(Self.lab.id))

        studioActions?.togglePin(sessionID: Self.sessionA)
        studioActions?.toggleMute(sessionID: Self.sessionA)

        #expect(studioActions?.isPinned(sessionID: Self.sessionA) == true)
        #expect(labActions?.isPinned(sessionID: Self.sessionA) == false, "釘選套到另一台主機的同一個 session")
        #expect(labActions?.isMuted(sessionID: Self.sessionA) == false, "靜音套到另一台主機的同一個 session")

        let relaunched = Self.model(channels, preferences: UserDefaultsHostChatPreferencesStore(defaults: defaults))
        relaunched.load()
        #expect(relaunched.agentList.actions(for: .host(Self.studio.id))?.isPinned(sessionID: Self.sessionA) == true)
        #expect(relaunched.agentList.actions(for: .host(Self.lab.id))?.isPinned(sessionID: Self.sessionA) == false)
    }

    @Test("沒有主機身分的舊版釘選、靜音明確丟棄(無法判斷屬於哪台主機)")
    func legacyPreferencesAreDiscarded() throws {
        let defaults = UserDefaults(suiteName: "MultiHostTests.legacy.\(UUID())")!
        let legacy = ChatPreferences(pinned: [Self.sessionA: Date()], muted: [Self.sessionA])
        defaults.set(try JSONEncoder().encode(legacy), forKey: "chatPreferences")

        let store = UserDefaultsHostChatPreferencesStore(defaults: defaults)

        #expect(store.store(for: .host(Self.studio.id)).load() == ChatPreferences())
        #expect(defaults.data(forKey: "chatPreferences") == nil, "舊資料沒有清掉")
    }

    @Test("草稿以主機分開：另一台主機同一個 pane 的聊天不會帶出這台的草稿")
    func draftsAreScopedByHost() {
        let model = Self.model(BridgesByAddress([:]))
        model.load()
        let paneID = "w1:pA"

        model.member(for: .host(Self.studio.id)).conversation(ChatRoute(host: .host(Self.studio.id), paneID: paneID), sessionID: Self.sessionA).draft = "studio draft"

        #expect(model.member(for: .host(Self.lab.id)).conversation(ChatRoute(host: .host(Self.lab.id), paneID: paneID), sessionID: Self.sessionA).draft == "")
        #expect(model.member(for: .host(Self.studio.id)).conversation(ChatRoute(host: .host(Self.studio.id), paneID: paneID), sessionID: Self.sessionA).draft == "studio draft")
    }

    @Test("對話快取以主機分開：刪除一台主機只清它的快取")
    func conversationCacheIsScopedByHost() async throws {
        let cache = InMemoryConversationCache()
        let store = MemoryHostStore()
        store.hosts = [Self.studio, Self.lab]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), conversationCache: cache, makeChannel: BridgesByAddress([:]).make)
        model.load()
        let cached = CachedConversation(sessionID: Self.sessionA, messages: [], metadata: TranscriptMetadata(), path: "/t", cursor: 0, windowStart: 0)
        await model.conversationCache(for: .host(Self.studio.id)).save(cached, chatKey: "w1:pA")

        #expect(await model.conversationCache(for: .host(Self.lab.id)).load(chatKey: "w1:pA") == nil)
        await model.conversationCache(for: .host(Self.lab.id)).save(cached, chatKey: "w1:pA")
        try await model.delete(Self.lab.id)
        #expect(await model.conversationCache(for: .host(Self.studio.id)).load(chatKey: "w1:pA") == cached)
    }

    @Test("聊天標題列的副標一律是主機名(#270),選取中主機也是")
    func conversationHeaderNamesHost() {
        let model = Self.model(BridgesByAddress([:]))
        model.load()
        model.select(.host(Self.studio.id))

        let other = model.member(for: .host(Self.lab.id)).conversation(ChatRoute(host: .host(Self.lab.id), paneID: "w1:pA"), sessionID: nil)
        let selected = model.member(for: .host(Self.studio.id)).conversation(ChatRoute(host: .host(Self.studio.id), paneID: "w1:pA"), sessionID: nil)

        #expect(other.header.segments == ["Lab"])
        #expect(selected.header.segments == ["Studio"])
    }

    @Test("聊天的送出管線有機密偵測(#302),每個聊天各一個")
    func conversationChecksSecrets() {
        let model = Self.model(BridgesByAddress([:]))
        model.load()

        let first = model.member(for: .host(Self.studio.id)).conversation(ChatRoute(host: .host(Self.studio.id), paneID: "w1:pA"), sessionID: nil)
        let second = model.member(for: .host(Self.lab.id)).conversation(ChatRoute(host: .host(Self.lab.id), paneID: "w1:pA"), sessionID: nil)

        #expect(first.secretCheck != nil)
        #expect(second.secretCheck != nil)
        #expect(first.secretCheck !== second.secretCheck)
    }

    @Test("已開啟的聊天：換選取中主機後標題列仍是自己的主機名;主機改名跟著改")
    func openedConversationHeaderFollowsSelection() throws {
        let model = Self.model(BridgesByAddress([:]))
        model.load()
        model.select(.host(Self.studio.id))
        let lab = model.member(for: .host(Self.lab.id)).conversation(ChatRoute(host: .host(Self.lab.id), paneID: "w1:pA"), sessionID: nil)
        let studio = model.member(for: .host(Self.studio.id)).conversation(ChatRoute(host: .host(Self.studio.id), paneID: "w1:pA"), sessionID: nil)

        model.select(.host(Self.lab.id))

        #expect(lab.header.segments == ["Lab"])
        #expect(studio.header.segments.first == "Studio")
        try model.rename(Self.studio.id, to: "Studio 2")
        #expect(studio.header.segments.first == "Studio 2")
    }

    @Test("主機頁的主機設定(#274):You should know、Codex 啟動器依那台主機取得，不是選取中主機;沒有這台主機時沒有")
    func hostSettingsFollowTheHost() {
        let model = Self.model(BridgesByAddress([:]))
        model.load()
        model.select(.host(Self.studio.id))

        let lab = model.member(for: .host(Self.lab.id)).settings()
        #expect(lab != nil)
        #expect(lab?.youShouldKnow === model.member(for: .host(Self.lab.id)).conversation(ChatRoute(host: .host(Self.lab.id), paneID: "w1:pA"), sessionID: nil).youShouldKnow)
        #expect(lab?.youShouldKnow !== model.youShouldKnow, "不該是選取中主機的")
        #expect(model.member(for: .host(Self.lab.id)).settings() == lab, "同一台主機每次拿到同一份(Codex 啟動器不重建)")
        #expect(model.member(for: .host(UUID())).settings() == nil)
    }

    /// 主機頁的 navigationDestination 每次重繪都會拿主機設定;拿的時候改了被觀察的狀態，SwiftUI 就無限重繪、主執行緒卡住。
    @Test("再拿一次同一台主機的主機設定不改 model 的被觀察狀態")
    func hostSettingsRepeatDoesNotMutateObservedState() {
        let model = Self.model(BridgesByAddress([:]))
        model.load()
        _ = model.member(for: .host(Self.lab.id)).settings()

        let changed = ObservedChange()
        withObservationTracking {
            _ = model.member(for: .host(Self.lab.id)).settings()
        } onChange: {
            changed.happened = true
        }
        _ = model.member(for: .host(Self.lab.id)).settings()

        #expect(!changed.happened)
    }

    @Test("主機圖示只存本機，以主機 id 為鍵;非選取中主機的列帶它的圖示")
    func hostIconsAreLocalPerHost() async {
        let defaults = UserDefaults(suiteName: "MultiHostTests.icons.\(UUID())")!
        let channels = BridgesByAddress(["studio": await Self.healthy(), "lab": await Self.healthy()])
        let model = Self.model(channels, icons: UserDefaultsHostIconStore(defaults: defaults))
        model.load()
        model.select(.host(Self.studio.id))

        model.setIcon(.rack, for: Self.lab.id)
        await model.agentList.load()

        #expect(model.rows.first { $0.id == Self.lab.id }?.icon == .rack)
        #expect(model.rows.first { $0.id == Self.studio.id }?.icon == .desktop, "沒選圖示的主機用預設圖示")
        #expect(Self.rows(model).filter { $0.host == .host(Self.lab.id) }.allSatisfy { $0.hostLabel?.icon == .rack })
        #expect(UserDefaultsHostIconStore(defaults: defaults).icon(for: Self.lab.id) == .rack)
    }

    @Test("機架圖示(GLOSSARY 避免 Server):選單名稱是 Rack;裝置上舊版存的 server 讀成機架")
    func rackIconReadsLegacyServer() {
        let defaults = UserDefaults(suiteName: "MultiHostTests.rack.\(UUID())")!
        defaults.set([Self.lab.id.uuidString: "server"], forKey: "hostIcons")
        let store = UserDefaultsHostIconStore(defaults: defaults)

        #expect(store.icon(for: Self.lab.id)?.rawValue == "rack")
        #expect(store.icon(for: Self.lab.id)?.title == "Rack")
        #expect(HostIcon.allCases.map(\.rawValue).contains("server") == false)
    }

    @Test("點通知：開配對主機上的聊天，不改選取中主機")
    func pushOpensChatOnPairedHostWithoutChangingSelection() {
        let model = Self.model(BridgesByAddress([:]))
        model.load()
        model.select(.host(Self.studio.id))
        let pairings = InMemoryPushPairingStore()
        pairings.setKeyHash("abc", forHost: Self.lab.id.uuidString)

        let destination = model.open(PushRoute(keyHash: "abc", paneID: "w1:pA"), pairings: pairings)

        #expect(model.selection == .host(Self.studio.id))
        #expect(destination == .chat(ChatRoute(host: .host(Self.lab.id), paneID: "w1:pA")))
    }
}

@Suite("列左側的 agent 種類圖示")
struct AgentKindSymbolTests {
    @Test("每種 agent 有自己的圖示，不認得的種類用終端機")
    func symbolsDifferByKind() {
        let kinds = ["claude", "codex", "agy", "gemini", "open_code", "github_copilot"]
        let symbols = kinds.map(AgentKindSymbol.name(for:))
        #expect(Set(symbols).count == kinds.count, "不同種類的圖示重複:\(symbols)")
        #expect(AgentKindSymbol.name(for: "antigravity") == AgentKindSymbol.name(for: "agy"))
        #expect(AgentKindSymbol.name(for: "something-new") == "terminal")
        #expect(!symbols.contains("terminal"))
    }
}

/// `withObservationTracking` 的 onChange 是 `@Sendable`,用來記有沒有被觸發。
final class ObservedChange: @unchecked Sendable {
    var happened = false
}
