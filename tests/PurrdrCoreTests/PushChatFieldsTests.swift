import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent
import Testing

/// 推播欄位統一(#1229、ADR-0032):標題 Tab 名稱、副標題「主機 · Workspace」、內文帶 Agent 短名。
/// NSE 只能連結 PurrdrNotificationContent(不能帶 PurrdrCore),所以縮寫規則在那裡有一份,這裡守它與聊天列的 `ChatRowLabels` 一致。
@Suite("推播欄位統一")
struct PushChatFieldsTests {
    private func userInfo(locKey: String? = "%@ needs you.", locArgs: [String]? = ["claude"], body: String? = nil) -> [AnyHashable: Any] {
        var alert: [String: Any] = [:]
        if let locKey { alert["loc-key"] = locKey }
        if let locArgs { alert["loc-args"] = locArgs }
        if let body { alert["body"] = body }
        return ["aps": ["alert": alert], "pairing": "h1", "pane": "w1:p1"]
    }

    // MARK: 縮寫與聊天列一致

    @Test("Agent 短名與聊天列的 ChatRowLabels 一致(所有已知種類)")
    func agentShortNamesMatchChatRows() {
        for agent in AgentID.allCases {
            #expect(PushChatFields.agentShortName(raw: agent.canonicalName) == ChatRowLabels.agentName(agent), "\(agent.canonicalName)")
        }
        #expect(PushChatFields.agentShortName(raw: "claude") == "Claude")
        #expect(PushChatFields.agentShortName(raw: "some-new-agent") == "some-new-agent")
    }

    @Test("主機名稱縮寫與聊天列一致")
    func hostNameMatchesChatRows() {
        for name in ["", "  ", "Studio", "Studio Mac", "12345678", "123456789", "Studio  Mac2", "我的工作用電腦主機", "  Mac  "] {
            #expect(PushChatFields.hostName(name) == ChatRowLabels.hostName(name), "\(name)")
        }
    }

    // MARK: 內文:Agent 短名

    @Test("新版內文:系統用原始 Agent 種類代入 %@,NSE 換成短名")
    func bodyUsesShortAgentName() {
        let info = userInfo(locArgs: ["claude"])
        #expect(PushChatFields.agentBody(current: "claude needs you.", userInfo: info) == "Claude needs you.")
    }

    @Test("內文不需要改:沒有 loc-args、沒有舊式 loc-key、未知 Agent、內文空白、已經是短名")
    func bodyUntouched() {
        #expect(PushChatFields.agentBody(current: "An agent needs you.", userInfo: userInfo(locKey: "An agent needs you.", locArgs: nil)) == nil)
        // 預約送出暫停的 loc-args 是 Tab 名稱,不是 Agent
        #expect(PushChatFields.agentBody(current: "Queue paused in claude.", userInfo: userInfo(locKey: "Queue paused in %@.", locArgs: ["claude"])) == nil)
        #expect(PushChatFields.agentBody(current: "some-new-agent needs you.", userInfo: userInfo(locArgs: ["some-new-agent"])) == nil)
        #expect(PushChatFields.agentBody(current: "", userInfo: userInfo()) == nil)
        #expect(PushChatFields.agentBody(current: "Claude needs you.", userInfo: userInfo()) == nil)
    }

    @Test("預覽開啟:預覽規則維持(取代內文);關閉時內文由短名規則處理")
    func previewKeepsBody() {
        let info = userInfo(body: "Fixed the login bug")
        #expect(PushNotificationEnrichment.previewBody(current: "Claude needs you.", userInfo: info) == "Fixed the login bug")
        #expect(PushNotificationEnrichment.previewBody(current: "Claude needs you.", userInfo: userInfo()) == nil)
        // 短名規則只看 loc-args,不被 body 影響
        #expect(PushChatFields.agentBody(current: "claude needs you.", userInfo: info) == "Claude needs you.")
    }

    // MARK: 副標題:主機 · Workspace

    @Test("後台副標題已有「主機 · Workspace」:主機名稱縮成 8 字")
    func subtitleAbbreviatesHost() {
        let result = PushNotificationEnrichment.enriched(
            title: "CSV 匯出", subtitle: "Studio Mac · ledger", userInfo: userInfo(), hostNames: ["h1": "Studio Mac"])
        #expect(result.title == "CSV 匯出")
        #expect(result.subtitle == "Studio… · ledger")
    }

    @Test("後台不知道主機名稱(副標題只有 Workspace):用本機對應表補成「主機 · Workspace」")
    func subtitleFallbackPrefixesHost() {
        let result = PushNotificationEnrichment.enriched(
            title: "CSV 匯出", subtitle: "ledger", userInfo: userInfo(), hostNames: ["h1": "Mac mini"])
        #expect(result.subtitle == "Mac mini · ledger")
    }

    @Test("沒有 Tab(標題是 Workspace)時副標題只有主機名稱:相同就不重複補")
    func subtitleHostOnlyNotDuplicated() {
        let result = PushNotificationEnrichment.enriched(
            title: "ledger", subtitle: "Mac mini", userInfo: userInfo(), hostNames: ["h1": "Mac mini"])
        #expect(result.subtitle == "Mac mini")
    }

    @Test("副標題空白:照舊由本機對應表補主機名稱")
    func subtitleEmptyStillFilled() {
        let result = PushNotificationEnrichment.enriched(title: "t", subtitle: "", userInfo: userInfo(), hostNames: ["h1": "Mac mini"])
        #expect(result.subtitle == "Mac mini")
    }

    @Test("舊後台(沒有 loc-args、舊 loc-key):副標題不動,維持現行顯示")
    func legacyPayloadUnchanged() {
        let info = userInfo(locKey: "An agent needs you.", locArgs: nil)
        let result = PushNotificationEnrichment.enriched(
            title: "ledger · Tab", subtitle: "Studio Mac", userInfo: info, hostNames: ["h1": "Other"])
        #expect(result.title == "ledger · Tab")
        #expect(result.subtitle == "Studio Mac")
    }

    @Test("新版副標題但對應表查不到:原樣")
    func noMapEntry() {
        let result = PushNotificationEnrichment.enriched(title: "t", subtitle: "ledger", userInfo: userInfo(), hostNames: [:])
        #expect(result.subtitle == "ledger")
    }
}
