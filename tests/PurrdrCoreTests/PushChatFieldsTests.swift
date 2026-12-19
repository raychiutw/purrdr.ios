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

    @Test("後台帶別名時,短名與正式名稱相同(#1501 起別名先解析成正式名稱)")
    func agentShortNameResolvesAliases() {
        #expect(PushChatFields.agentShortName(raw: "claude-code") == "Claude")
        #expect(PushChatFields.agentShortName(raw: "github_copilot") == PushChatFields.agentShortName(raw: "copilot"))
    }

    @Test("主機名稱縮寫與聊天列一致")
    func hostNameMatchesChatRows() {
        for name in ["", "  ", "Studio", "Studio Mac", "12345678", "123456789", "Studio  Mac2", "我的工作用電腦主機", "  Mac  "] {
            #expect(PushChatFields.hostName(name) == ChatRowLabels.hostName(name), "\(name)")
        }
    }

    // MARK: 內文:由 loc-key 與 loc-args 自行組出,不依賴 body

    @Test("內文只靠 loc-key 與 loc-args 組出(server 不送 body):英文與繁中")
    func bodyComposedFromLocKey() {
        let info = userInfo(locArgs: ["claude"])
        #expect(PushChatFields.agentBody(userInfo: info, languages: ["en-US"]) == "Claude needs you.")
        #expect(PushChatFields.agentBody(userInfo: info, languages: ["zh-Hant-TW"]) == "Claude 需要你。")
        #expect(PushChatFields.agentBody(userInfo: userInfo(locKey: "%@ finished a long task.", locArgs: ["codex"]), languages: ["en"]) == "Codex finished a long task.")
        for key in PushChatFields.agentLocKeys {
            #expect(PushChatFields.agentBody(userInfo: userInfo(locKey: key, locArgs: ["claude"]), languages: ["en"]) != nil, "\(key)")
            #expect(PushChatFields.agentBody(userInfo: userInfo(locKey: key, locArgs: ["claude"]), languages: ["zh-Hant"]) != nil, "\(key)")
        }
    }

    @Test("body 為空、body 是舊 loc-key 解析文字、body 是預覽:組字結果都不受 body 影響")
    func bodyIndependentOfBody() {
        for body in [nil, "", "An agent needs you.", "claude needs you.", "Fixed the login bug"] {
            let info = userInfo(body: body)
            #expect(PushChatFields.agentBody(userInfo: info, languages: ["en"]) == "Claude needs you.", "body=\(body ?? "nil")")
        }
    }

    @Test("內文不需要改:沒有 loc-args、舊式 loc-key、loc-key 不認得、預約暫停(loc-args 是 Tab)、空的 Agent")
    func bodyUntouched() {
        #expect(PushChatFields.agentBody(userInfo: userInfo(locKey: "An agent needs you.", locArgs: nil), languages: ["en"]) == nil)
        #expect(PushChatFields.agentBody(userInfo: userInfo(locKey: "Queue paused in %@.", locArgs: ["claude"]), languages: ["en"]) == nil)
        #expect(PushChatFields.agentBody(userInfo: userInfo(locKey: "Something new %@", locArgs: ["claude"]), languages: ["en"]) == nil)
        #expect(PushChatFields.agentBody(userInfo: userInfo(locArgs: [""]), languages: ["en"]) == nil)
        #expect(PushChatFields.agentBody(userInfo: userInfo(locArgs: nil), languages: ["en"]) == nil)
    }

    @Test("不認得的 Agent:用原文組出")
    func unknownAgentUsesRaw() {
        #expect(PushChatFields.agentBody(userInfo: userInfo(locArgs: ["some-new-agent"]), languages: ["en"]) == "some-new-agent needs you.")
    }

    @Test("預覽開啟:預覽規則維持(取代內文);關閉時沒有 body 不動")
    func previewKeepsRule() {
        #expect(PushNotificationEnrichment.previewBody(current: "Claude needs you.", userInfo: userInfo(body: "Fixed the login bug")) == "Fixed the login bug")
        #expect(PushNotificationEnrichment.previewBody(current: "Claude needs you.", userInfo: userInfo()) == nil)
    }

    // MARK: 副標題:主機 · Workspace(結構判斷,不比對本機主機名稱)

    @Test("後台副標題「主機 · Workspace」:主機縮成 8 字")
    func subtitleAbbreviatesHost() {
        let result = PushNotificationEnrichment.enriched(
            title: "CSV 匯出", subtitle: "Studio Mac · ledger", userInfo: userInfo(), hostNames: ["h1": "Studio Mac"])
        #expect(result.title == "CSV 匯出")
        #expect(result.subtitle == "Studio… · ledger")
    }

    @Test("使用者改過主機名稱(本機名稱與後台不同):不誤補成「新名 · 舊名」")
    func renamedHostNotDoubled() {
        let single = PushNotificationEnrichment.enriched(title: "ledger", subtitle: "OldName", userInfo: userInfo(), hostNames: ["h1": "New Name"])
        #expect(single.subtitle == "OldName")
        let full = PushNotificationEnrichment.enriched(title: "Tab", subtitle: "OldName · ledger", userInfo: userInfo(), hostNames: ["h1": "New Name"])
        #expect(full.subtitle == "OldName · ledger")
    }

    @Test("Workspace 名稱含「 · 」:只在第一個分隔縮寫主機,其餘原樣")
    func workspaceContainingSeparator() {
        let result = PushNotificationEnrichment.enriched(
            title: "Tab", subtitle: "Studio Mac · app · v2", userInfo: userInfo(), hostNames: ["h1": "Studio Mac"])
        #expect(result.subtitle == "Studio… · app · v2")
    }

    @Test("缺 Tab(標題是 Workspace、副標題只有主機名稱)或後台沒有主機(只有 Workspace):單段一律不動、不補")
    func singleSegmentUntouched() {
        let noTab = PushNotificationEnrichment.enriched(title: "ledger", subtitle: "Mac mini", userInfo: userInfo(), hostNames: ["h1": "Mac mini"])
        #expect(noTab.subtitle == "Mac mini")
        let noHost = PushNotificationEnrichment.enriched(title: "Tab", subtitle: "a-long-workspace", userInfo: userInfo(), hostNames: ["h1": "Mac mini"])
        #expect(noHost.subtitle == "a-long-workspace")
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
}
