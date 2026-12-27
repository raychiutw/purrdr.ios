import Foundation
import PurrdrCore
import PurrdrNotificationContent
import Testing

/// 即時動態與小工具的內容規則(#763、purrdr.server#54 的 app 端對應):一張、最多 3 列、「需要你」優先、
/// 過期規則、不含對話內容與標題、點開的目標。
@Suite("即時動態規則")
struct LiveActivityRulesTests {
    static let now = 1_800_000_000

    static func row(_ id: String, _ state: LiveActivityRowState, age: Int = 0, approval: String? = nil) -> LiveActivityRow {
        LiveActivityRow(
            id: id, agent: "claude", state: state, host: "書房", pairing: "k1", approvalId: approval, updatedAt: now - age)
    }

    @Test("超過 3 列:需要你優先,其次執行中、完成;同狀態新的在前;多的計入 hidden,needsYou 含被省略的")
    func ordersAndLimitsToFiveRows() {
        let rows = [
            Self.row("d1", .done, age: 10), Self.row("r1", .running, age: 50), Self.row("w1", .waiting, age: 300),
            Self.row("r2", .running, age: 5), Self.row("w2", .waiting, age: 100), Self.row("d2", .done, age: 1),
            Self.row("w3", .waiting, age: 200),
        ]
        let content = LiveActivityRules.compose(rows, now: Self.now)
        #expect(content.rows.map(\.id) == ["w2", "w3", "w1"])
        #expect(content.hidden == 4)
        #expect(content.needsYou == 3)
    }

    @Test("需要你比較多時被省略的也算進 needsYou")
    func needsYouCountsHiddenWaitingRows() {
        let rows = (0..<7).map { Self.row("w\($0)", .waiting, age: $0) }
        let content = LiveActivityRules.compose(rows, now: Self.now)
        #expect(content.rows.count == 3)
        #expect(content.hidden == 4)
        #expect(content.needsYou == 7)
    }

    @Test("同狀態同時間:依 id 排,結果固定")
    func tieBreaksById() {
        let content = LiveActivityRules.compose([Self.row("b", .running), Self.row("a", .running)], now: Self.now)
        #expect(content.rows.map(\.id) == ["a", "b"])
    }

    @Test("過期:執行中 2 小時、等待中 24 小時、完成 15 分;到點即過期")
    func expiryByState() {
        #expect(LiveActivityRules.isExpired(Self.row("r", .running, age: 2 * 3600 - 1), now: Self.now) == false)
        #expect(LiveActivityRules.isExpired(Self.row("r", .running, age: 2 * 3600), now: Self.now))
        #expect(LiveActivityRules.isExpired(Self.row("w", .waiting, age: 24 * 3600 - 1), now: Self.now) == false)
        #expect(LiveActivityRules.isExpired(Self.row("w", .waiting, age: 24 * 3600), now: Self.now))
        #expect(LiveActivityRules.isExpired(Self.row("d", .done, age: 15 * 60 - 1), now: Self.now) == false)
        #expect(LiveActivityRules.isExpired(Self.row("d", .done, age: 15 * 60), now: Self.now))
    }

    @Test("過期的列不佔 3 列名額,也不算 hidden 與 needsYou")
    func expiredRowsDoNotTakeSlots() {
        var rows = (0..<5).map { Self.row("d\($0)", .done, age: 20 * 60) }
        rows.append(Self.row("r1", .running))
        let content = LiveActivityRules.compose(rows, now: Self.now)
        #expect(content.rows.map(\.id) == ["r1"])
        #expect(content.hidden == 0)
        #expect(content.isEmpty == false)
        #expect(LiveActivityRules.compose(Array(rows.dropLast()), now: Self.now).isEmpty)
    }

    @Test("下一個過期時間:最早到期的那列(給小工具排時間線與 stale-date)")
    func nextExpiry() {
        let rows = [Self.row("r", .running, age: 100), Self.row("d", .done, age: 60)]
        let content = LiveActivityRules.compose(rows, now: Self.now)
        #expect(LiveActivityRules.nextExpiry(of: content) == Self.now - 60 + 15 * 60)
        #expect(LiveActivityRules.nextExpiry(of: .empty) == nil)
    }

    @Test("編碼只有約定的欄位:沒有標題、workspace、對話內容")
    func encodedContentHasOnlyAgreedFields() throws {
        let content = LiveActivityRules.compose([Self.row("p1", .waiting, approval: "ap1")], now: Self.now)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(content)) as? [String: Any])
        #expect(Set(object.keys) == ["rows", "hidden", "needsYou"])
        let row = try #require((object["rows"] as? [[String: Any]])?.first)
        #expect(Set(row.keys) == ["id", "agent", "state", "host", "pairing", "approvalId", "updatedAt"])
        #expect(row["updatedAt"] as? Int == Self.now)
    }

    @Test("讀後台推來的 content-state:updatedAt 是整數秒,不認得的狀態不讓整份失敗")
    func decodesBackendContentState() throws {
        let json = """
        {"rows":[{"id":"w1:p1","agent":"claude","state":"waiting","host":null,"pairing":"abc","approvalId":"ap9","updatedAt":1800000000},
                 {"id":"x","agent":"codex","state":"sleeping","host":"家裡","pairing":"abc","approvalId":null,"updatedAt":1800000001}],
         "hidden":0,"needsYou":1}
        """
        let content = try JSONDecoder().decode(LiveActivityContentState.self, from: Data(json.utf8))
        #expect(try content.rows.element(at: 0).state == .waiting)
        #expect(try content.rows.element(at: 0).approvalId == "ap9")
        #expect(try content.rows.element(at: 0).host == nil)
        #expect(try content.rows.element(at: 1).state == .unknown)
    }

    @Test("點開的連結:帶主機配對與 Agent,需要你多帶核准卡;只能解析自己的格式")
    func deepLinkRoundTrips() throws {
        let row = Self.row("w1:p1", .waiting, approval: "ap1")
        let link = LiveActivityLink(row: row)
        let url = link.url
        #expect(url.scheme == "purrdr")
        #expect(LiveActivityLink(url: url) == link)
        #expect(LiveActivityLink(url: url)?.approvalId == "ap1")
        #expect(LiveActivityLink(url: try #require(URL(string: "purrdr://settings"))) == nil)
        #expect(LiveActivityLink(url: try #require(URL(string: "purrdr://activity?pairing=k1"))) == nil)
        #expect(LiveActivityLink(url: try #require(URL(string: "https://example.com/activity?pairing=k1&id=p"))) == nil)
    }

    @Test("沒有 Agent 的小工具連結只開 app")
    func overviewLinkIsPlainOpen() {
        #expect(LiveActivityLink.overviewURL.absoluteString == "purrdr://chats")
    }

    @Test("Agent 顯示名稱:認得的種類用正式名稱,不認得的原樣")
    func agentDisplayNames() {
        #expect(LiveActivityRules.agentName("claude") == "Claude Code")
        #expect(LiveActivityRules.agentName("codex") == "Codex")
        #expect(LiveActivityRules.agentName("agy") == "Antigravity")
        #expect(LiveActivityRules.agentName("zed") == "zed")
    }
}

@Suite("小工具快照")
struct LiveActivitySnapshotTests {
    @Test("存進共用位置、取回;清除後沒有內容")
    func saveLoadClear() {
        let store = InMemoryLiveActivitySnapshot()
        let content = LiveActivityRules.compose([LiveActivityRulesTests.row("p", .running)], now: LiveActivityRulesTests.now)
        store.save(content)
        #expect(store.load() == content)
        store.clear()
        #expect(store.load() == nil)
    }

    @Test("讀取時過期的列已拿掉(登出後或很久沒開 app,小工具不顯示舊資料)")
    func loadDropsExpiredRows() {
        let store = InMemoryLiveActivitySnapshot()
        let now = LiveActivityRulesTests.now
        let content = LiveActivityContentState(
            rows: [LiveActivityRulesTests.row("d", .done, age: 20 * 60), LiveActivityRulesTests.row("r", .running)], hidden: 0, needsYou: 0)
        store.save(content)
        let visible = LiveActivityRules.visible(store.load(), now: now)
        #expect(visible.rows.map(\.id) == ["r"])
        #expect(LiveActivityRules.visible(nil, now: now).isEmpty)
    }

    @Test("UserDefaults 版本:用 App Group 識別碼、同一組資料可往返")
    func userDefaultsRoundTrip() {
        let suite = "test.liveactivity.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsLiveActivitySnapshot(suiteName: suite)
        let content = LiveActivityRules.compose([LiveActivityRulesTests.row("p", .waiting)], now: LiveActivityRulesTests.now)
        store.save(content)
        #expect(store.load() == content)
        store.clear()
        #expect(store.load() == nil)
        #expect(UserDefaultsLiveActivitySnapshot.appGroupID == "group.com.raychiu.purrdr")
    }
}

@Suite("即時動態權杖:對帳與後台 wire")
struct LiveActivityTokenWireTests {
    @Test("活動權杖沒有了、後台還記著:同一輪送出移除")
    func removesRegisteredTokenWhenGone() {
        let observed = PushObservedState(registeredActivityToken: "act1")
        #expect(PushReconciler.plan(desired: PushDesiredState(deviceToken: nil), observed: observed) == [.removeActivityToken])
        #expect(PushObservedState(registeredActivityToken: "act1").applying(.removeActivityToken).registeredActivityToken == nil)
    }

    @Test("註冊:PUT 帶 deviceId、pushToken、environment;移除:DELETE 帶 deviceId")
    func tokenWire() async throws {
        let backend = MemberSessionPushDevicesTests.FakeBackend([:])
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        let session = MemberSession(transport: backend, tokenStore: tokens)
        let device = try #require(PushDeviceID(rawValue: MemberSessionPushDevicesTests.thisDevice))

        try await session.registerLiveActivityToken(deviceID: device, token: "ab12", environment: .sandbox)
        try await session.removeLiveActivityToken(deviceID: device)

        let put = try #require(backend.requests.first)
        #expect(put.method == "PUT")
        #expect(put.path == "/v1/members/me/live-activity-token")
        let body = try #require(put.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == ["deviceId": device.backendValue, "pushToken": "ab12", "environment": "sandbox"])
        let delete = try #require(backend.requests.last)
        #expect(delete.method == "DELETE")
        #expect(delete.path == "/v1/members/me/live-activity-token")
        #expect(delete.query.contains(URLQueryItem(name: "deviceId", value: device.backendValue)))
    }
}
