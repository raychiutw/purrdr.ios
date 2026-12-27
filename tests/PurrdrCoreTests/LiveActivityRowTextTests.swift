import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent
import Testing

/// 即時動態每列欄位、各列連結、與聊天排序共用的狀態順序(#1227、ADR-0032)。
@Suite("即時動態每列欄位")
struct LiveActivityRowTextTests {
    static let now = 1_800_000_000

    static func row(
        _ id: String, _ state: LiveActivityRowState = .running, host: String? = "書房", pairing: String = "k1", workspace: String? = "ledger",
        tab: String? = "修 bug", agent: String = "claude", age: Int = 0, approval: String? = nil
    ) -> LiveActivityRow {
        LiveActivityRow(
            id: id, agent: agent, state: state, host: host, pairing: pairing, approvalId: approval, updatedAt: now - age,
            workspace: workspace, tab: tab)
    }

    @Test("單一主機:標題是 Tab 名稱,副標題省略主機,只有 Workspace · Agent 短名")
    func singleHostOmitsHost() {
        let text = LiveActivityRules.text(for: Self.row("p1"), showsHost: false)
        #expect(text.title == "修 bug")
        #expect(text.detail == "ledger · Claude")
    }

    @Test("多台主機:副標題帶主機(超過 8 字縮成 7 字加刪節號)")
    func multipleHostsShowHost() throws {
        let rows = [Self.row("p1", host: "Studio Mac Pro Max", pairing: "k1"), Self.row("p2", host: "書房", pairing: "k2")]
        #expect(LiveActivityRules.showsHost(in: rows))
        #expect(try LiveActivityRules.text(for: rows.element(at: 0), showsHost: true).detail == "Studio… · ledger · Claude")
        #expect(try LiveActivityRules.text(for: rows.element(at: 1), showsHost: true).detail == "書房 · ledger · Claude")
    }

    @Test("同一台主機的多列不算多台主機")
    func sameHostIsSingle() {
        #expect(!LiveActivityRules.showsHost(in: [Self.row("p1"), Self.row("p2")]))
    }

    @Test("後端沒帶 Tab 與 Workspace:退回舊顯示(Agent 全名 + 主機)")
    func fallsBackToLegacyDisplay() {
        let text = LiveActivityRules.text(for: Self.row("p1", workspace: nil, tab: nil), showsHost: false)
        #expect(text.title == "Claude Code")
        #expect(text.detail == "書房")
    }

    @Test("只缺 Tab:標題退回 Agent 名稱,副標題仍有 Workspace")
    func missingTabKeepsWorkspace() {
        let text = LiveActivityRules.text(for: Self.row("p1", tab: nil), showsHost: false)
        #expect(text.title == "Claude Code")
        #expect(text.detail == "ledger · Claude")
    }

    @Test("content-state 缺新欄位也能解碼;有新欄位就讀進來")
    func decodesWithAndWithoutNewFields() throws {
        let old = #"{"rows":[{"id":"p1","agent":"claude","state":"waiting","host":null,"pairing":"k1","approvalId":"a1","updatedAt":1}],"hidden":0,"needsYou":1}"#
        let decoded = try JSONDecoder().decode(LiveActivityContentState.self, from: Data(old.utf8))
        #expect(try decoded.rows.element(at: 0).workspace == nil && decoded.rows.element(at: 0).tab == nil)
        let new = #"{"rows":[{"id":"p1","agent":"claude","state":"running","host":"書房","pairing":"k1","approvalId":null,"updatedAt":1,"workspace":"ledger","tab":"修 bug"}],"hidden":0,"needsYou":0}"#
        let row = try JSONDecoder().decode(LiveActivityContentState.self, from: Data(new.utf8)).rows.element(at: 0)
        #expect(row.workspace == "ledger" && row.tab == "修 bug")
    }

    @Test("沒有名稱時不編出 workspace、tab 欄位(與舊格式相同)")
    func encodesNamesOnlyWhenPresent() throws {
        let plain = try JSONEncoder().encode(Self.row("p1", workspace: nil, tab: nil))
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("workspace") && !text.contains("tab"))
    }

    @Test("最多 3 列")
    func limitsToThreeRows() {
        let rows = (0..<5).map { Self.row("p\($0)", age: $0) }
        let content = LiveActivityRules.compose(rows, now: Self.now)
        #expect(content.rows.count == 3)
        #expect(content.hidden == 2)
    }

    @Test("每一列各自一個連結,帶自己的 pairing 與 id;只有需要你且有核准卡才帶 approval")
    func eachRowHasOwnLink() throws {
        let rows = [
            Self.row("w1", .waiting, pairing: "kA", approval: "ap1"), Self.row("r1", .running, pairing: "kB", approval: "ignored"),
            Self.row("w2", .waiting, pairing: "kA"),
        ]
        let urls = rows.map { LiveActivityLink(row: $0).url }
        #expect(Set(urls).count == 3)
        #expect(try LiveActivityLink(url: urls.element(at: 0)) == LiveActivityLink(pairing: "kA", agentID: "w1", approvalId: "ap1"))
        #expect(try LiveActivityLink(url: urls.element(at: 1)) == LiveActivityLink(pairing: "kB", agentID: "r1", approvalId: nil))
        #expect(try LiveActivityLink(url: urls.element(at: 2))?.approvalId == nil)
        #expect(LiveActivityLink.overviewURL.absoluteString == "purrdr://chats")
    }

    @Test("列順序與聊天排序的狀態順序規則一致(ChatStatusOrder):需要你 → 進行中 → 完成,同級最近在前")
    func orderMatchesChatStatusOrder() {
        let states: [(LiveActivityRowState, AgentStatus)] = [(.waiting, .blocked), (.running, .working), (.done, .done)]
        for (a, sa) in states {
            for (b, sb) in states {
                let lhs = Self.row("a", a, age: 0), rhs = Self.row("b", b, age: 100)
                let composed = LiveActivityRules.compose([rhs, lhs], now: Self.now).rows.first?.id == "a"
                let shared = ChatStatusOrder.isOrderedBefore(
                    (ChatStatusOrder.tier(of: sa), .date(Date(timeIntervalSince1970: TimeInterval(lhs.updatedAt)))),
                    (ChatStatusOrder.tier(of: sb), .date(Date(timeIntervalSince1970: TimeInterval(rhs.updatedAt))))) 
                #expect(shared != nil)
                #expect(composed == shared, "\(a) vs \(b)")
            }
        }
    }

    @Test("同狀態同時間:共用規則回 nil(相等),列依 id 固定順序")
    func tiesBreakById() {
        for (state, status) in [(LiveActivityRowState.waiting, AgentStatus.blocked), (.running, .working), (.done, .done)] {
            let time = AgentRow.Time.date(Date(timeIntervalSince1970: TimeInterval(Self.now)))
            let shared = ChatStatusOrder.isOrderedBefore((ChatStatusOrder.tier(of: status), time), (ChatStatusOrder.tier(of: status), time))
            #expect(shared == nil, "\(state)")
            let ids = LiveActivityRules.compose([Self.row("b", state), Self.row("a", state)], now: Self.now).rows.map(\.id)
            #expect(ids == ["a", "b"], "\(state)")
        }
    }
}
