import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 需要你的聊天(#531、#1225):沒有獨立段落,只在單一列表依「需要你優先」排序出現;「剛剛」標記指向最新轉變的那一列。
///
/// 錄製的 snapshot:`w1:p6`(tab t6)idle,`w1:pA`(tA)、`w1:pB`(tB)working;改動：pA、pB 改成需要你。
@MainActor
@Suite("聊天列表的需要你")
struct NeedsYouSectionTests {
    static func model(blocked: [String] = ["w1:pA", "w1:pB"]) async -> HostsModel {
        await SpacesViewTests.model { response in
            // 改動：指定的 Agent 改成需要你。
            for pane in blocked { SnapshotEdit.agent(pane, in: &response) { $0["agent_status"] = "blocked" } }
        }
    }

    /// 讓 `needsYou` 認得「誰先誰後」:依序一個個變成需要你(後面的較新)。
    static func order(_ model: HostsModel, _ panes: [String]) {
        let needsYou = model.agentList.needsYou
        needsYou.apply(.init(hosts: [.init(host: .demo, blocked: [])], current: []))
        for index in panes.indices {
            needsYou.apply(.init(
                hosts: [.init(host: .demo, blocked: panes[...index].map { .init(paneID: $0, isMuted: false) })], current: []))
        }
    }

    /// 驅動 `needsYou`(正式 app 由 `run` 驅動):段落只列 `others`(排除靜音與目前開著的)。
    static func drive(_ model: HostsModel, _ panes: [String], muted: Set<String> = [], current: Set<ChatRoute> = []) {
        model.agentList.needsYou.apply(.init(
            hosts: [.init(host: .demo, blocked: panes.map { .init(paneID: $0, isMuted: muted.contains($0)) })], current: current))
    }

    static func keys(_ model: HostsModel) -> [String] { model.agentList.chatRows(in: .chats).map(\.key) }

    @Test("需要你的聊天只在單一列表裡,排在沒有需要你的前面(沒有獨立段落)")
    func blockedChatsLeadTheSingleList() async {
        let model = await Self.model()
        let keys = Self.keys(model)

        #expect(keys.filter { $0 == "w1:tA" || $0 == "w1:tB" }.count == 2, "每個需要你的聊天只出現一次")
        #expect(Set(keys.prefix(2)) == ["w1:tA", "w1:tB"], "需要你的在前:\(keys)")
        #expect(keys.contains("w1:t6"))
    }

    @Test("沒有需要你的聊天時,列表仍照排序列出(進行中在前)")
    func noneBlocked() async {
        let model = await Self.model(blocked: [])

        #expect(Self.keys(model).count == model.agentList.spacesSections(in: .chats).flatMap(\.tabs).count)
        #expect(Set(Self.keys(model).prefix(2)) == ["w1:tA", "w1:tB"], "進行中的在閒置前面")
    }

    @Test("搜尋套用在單一列表;主機篩選不濾掉需要你的")
    func searchAndHostFilterApply() async throws {
        let model = await Self.model()
        let target = try #require(model.agentList.chatRows(in: .chats).first { $0.key == "w1:tB" })

        model.agentList.query = try #require(target.searchTerms.first)
        #expect(Self.keys(model) == ["w1:tB"])

        model.agentList.query = "查無此聊天 zzz"
        #expect(Self.keys(model).isEmpty)

        model.agentList.query = ""
        model.agentList.currentHost = .host(UUID())
        #expect(Set(Self.keys(model)) == ["w1:tA", "w1:tB"], "別台主機只剩需要你的列(不受主機篩選),其餘濾掉")
    }

    @Test("「剛剛」:指向最新轉變成需要你的那一列")
    func justNowIsLatestTransition() async {
        let model = await Self.model()
        Self.order(model, ["w1:pA", "w1:pB"])

        #expect(model.agentList.justNowTabID(in: .chats) == "\(HostSelection.demo.storedValue)/w1:tB")
    }

    @Test("「剛剛」:一開始就需要你的(不是看著它轉變的)沒有標記")
    func noJustNowWithoutTransition() async {
        let model = await Self.model()
        model.agentList.needsYou.apply(.init(
            hosts: [.init(host: .demo, blocked: [.init(paneID: "w1:pA", isMuted: false), .init(paneID: "w1:pB", isMuted: false)])],
            current: []))

        #expect(model.agentList.justNowTabID(in: .chats) == nil)
    }

    @Test("聊天排序改變列表順序(需要你優先 → 名稱)")
    func chatSortChangesRows() async {
        let model = await Self.model()
        let first = Self.keys(model)
        model.agentList.chatSort = .name

        #expect(Self.keys(model).count == first.count)
        #expect(model.agentList.chatRows(in: .chats).map { $0.tabName ?? $0.contentTitle } == model.agentList.chatRows(in: .chats).map { $0.tabName ?? $0.contentTitle }.sorted {
            $0.compare($1, options: [.caseInsensitive, .diacriticInsensitive, .numeric]) == .orderedAscending
        })
    }

    @Test("「剛剛」有固定文字(畫面與 VoiceOver 共用)")
    func texts() {
        #expect(JustNowLabel.text == String(localized: "Just now"))
    }
}
