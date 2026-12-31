import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 單一列表的列(#1225):需要你的聊天不受目前主機篩選(像已釘選組);釘選組不受排序與篩選影響、只出現一次;「剛剛」標記。
@MainActor
@Suite("聊天列:需要你不受主機篩選")
struct ChatRowsFilterTests {
    typealias Fixture = UnreadPinnedTests

    /// Studio 一般;Lab 的 `w1:p6` 需要你(其餘 `w1:pA`、`w1:pB` 進行中、不需要你)。
    static func twoHosts(labBlocked: Bool = true) async -> (MergedAgentListModel, studio: Fixture.Host, lab: Fixture.Host) {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let lab = await Fixture.host(Fixture.lab, name: "Lab", clock: clock, snapshots: [labBlocked ? {
            SnapshotEdit.agent("w1:p6", in: &$0) { $0["agent_status"] = "blocked" }
        } : nil])
        let model = Fixture.merged([studio, lab])
        await model.load()
        return (model, studio, lab)
    }

    static func ids(_ model: MergedAgentListModel) -> [String] { model.chatRows(in: .chats).map(\.id) }
    static var labP6: String { "\(Fixture.lab.storedValue)/w1:t6" }

    @Test("篩選 Studio 時,Lab 需要你的聊天仍在列表;Lab 非需要你的不在")
    func blockedChatsOfOtherHostsStayVisible() async {
        let (model, _, _) = await Self.twoHosts()
        model.currentHost = Fixture.studio

        let ids = Self.ids(model)
        #expect(ids.contains(Self.labP6), "別台主機需要你的聊天要在列表:\(ids)")
        #expect(ids.filter { $0.hasPrefix(Fixture.lab.storedValue) } == [Self.labP6], "別台主機非需要你的不該在列表")
        #expect(ids.first == Self.labP6, "需要你優先:排在最前")
    }

    @Test("沒有主機篩選時不重複")
    func noDuplicatesWithoutFilter() async {
        let (model, _, _) = await Self.twoHosts()
        let ids = Self.ids(model)
        #expect(Set(ids).count == ids.count)
        #expect(ids.filter { $0 == Self.labP6 }.count == 1)
    }

    @Test("別台主機需要你、但已釘選:只在已釘選組,不在列表")
    func pinnedBlockedOfOtherHostOnlyInPinnedGroup() async {
        let (model, _, lab) = await Self.twoHosts()
        model.currentHost = Fixture.studio
        lab.source.actions.togglePin(sessionID: Fixture.sessionP6)

        #expect(!Self.ids(model).contains(Self.labP6))
        #expect(model.pinnedTabs(in: .chats).map(\.id) == [Self.labP6])
    }

    @Test("搜尋照搜尋規則:需要你的列不符合搜尋字串就不列")
    func searchStillFiltersBlockedRows() async {
        let (model, _, _) = await Self.twoHosts()
        model.currentHost = Fixture.studio
        model.query = "查無此聊天 zzz"
        #expect(model.chatRows(in: .chats).isEmpty)
    }

    @Test("釘選組在名稱與主機排序、主機篩選下只出現一次、順序不變")
    func pinnedGroupStableUnderSortAndFilter() async {
        let (model, studio, lab) = await Self.twoHosts()
        lab.source.actions.togglePin(sessionID: Fixture.sessionP6)
        studio.source.actions.togglePin(sessionID: Fixture.sessionA)
        let pinned = model.pinnedTabs(in: .chats).map(\.id)
        #expect(pinned.count == 2)

        for order in ChatSortOrder.allCases {
            model.chatSort = order
            for host in [nil, Fixture.studio, Fixture.lab] as [HostSelection?] {
                model.currentHost = host
                #expect(model.pinnedTabs(in: .chats).map(\.id) == pinned, "\(order) / \(String(describing: host))")
                #expect(Set(Self.ids(model)).isDisjoint(with: pinned), "釘選的不該又出現在列表")
            }
        }
    }

    @Test("切換排序:列表輸出順序真的改變(不只重算次數)")
    func sortSwitchChangesOutput() async {
        let (model, _, _) = await Self.twoHosts()
        model.chatSort = .host
        let byHost = Self.ids(model)
        #expect(byHost == byHost.sorted { lhs, rhs in
            (lhs.hasPrefix(Fixture.lab.storedValue) ? "Lab" : "Studio") < (rhs.hasPrefix(Fixture.lab.storedValue) ? "Lab" : "Studio")
        }, "主機排序:Lab 在 Studio 前:\(byHost)")
        model.chatSort = .needsYouFirst
        #expect(Self.ids(model).first == Self.labP6)
        #expect(Self.ids(model) != byHost)
    }

    // MARK: - 「剛剛」

    static func transition(_ model: MergedAgentListModel, host: HostSelection, pane: String, muted: Bool = false) {
        model.needsYou.apply(.init(hosts: [.init(host: host, blocked: [])], current: []))
        model.needsYou.apply(.init(hosts: [.init(host: host, blocked: [.init(paneID: pane, isMuted: muted)])], current: []))
    }

    @Test("「剛剛」:別台主機的需要你在主機篩選下仍有標記")
    func justNowSurvivesHostFilter() async {
        let (model, _, _) = await Self.twoHosts()
        Self.transition(model, host: Fixture.lab, pane: "w1:p6")
        model.currentHost = Fixture.studio
        #expect(model.justNowTabID(in: .chats) == Self.labP6)
    }

    @Test("「剛剛」:已釘選的列也有標記")
    func justNowOnPinnedRow() async {
        let (model, _, lab) = await Self.twoHosts()
        lab.source.actions.togglePin(sessionID: Fixture.sessionP6)
        Self.transition(model, host: Fixture.lab, pane: "w1:p6")
        #expect(model.justNowTabID(in: .chats) == Self.labP6)
        #expect(model.pinnedTabs(in: .chats).map(\.id) == [Self.labP6])
    }

    @Test("「剛剛」:靜音的沒有標記;被搜尋濾掉的沒有標記")
    func justNowMutedOrSearchedOut() async {
        let (model, _, _) = await Self.twoHosts()
        Self.transition(model, host: Fixture.lab, pane: "w1:p6", muted: true)
        #expect(model.justNowTabID(in: .chats) == nil)

        Self.transition(model, host: Fixture.lab, pane: "w1:p6")
        #expect(model.justNowTabID(in: .chats) == Self.labP6)
        model.query = "查無此聊天 zzz"
        #expect(model.justNowTabID(in: .chats) == nil)
    }
}
