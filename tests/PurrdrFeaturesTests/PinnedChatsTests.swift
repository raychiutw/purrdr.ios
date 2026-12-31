import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 釘選聊天(#1226、ADR-0032):已釘選組固定在最上面,不受目前主機與狀態影響,依釘選順序;沒有釘選時是空的。
@MainActor
@Suite("釘選聊天")
struct PinnedChatsTests {
    typealias Fixture = UnreadPinnedTests

    static func panes(_ model: MergedAgentListModel) -> [String] {
        model.pinnedTabs(in: .chats).compactMap { $0.agent.map { "\($0.host.storedValue)/\($0.paneID)" } }
    }

    @Test("沒有釘選時整組是空的")
    func emptyWhenNothingPinned() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let model = Fixture.merged([studio])
        await model.load()
        #expect(model.pinnedTabs(in: .chats).isEmpty)
    }

    @Test("依釘選順序,新釘的排最後(與列表順序、狀態無關)")
    func orderedByPinTimeNewestLast() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock, snapshots: [{
            SnapshotEdit.agent("w1:p6", in: &$0) { $0["agent_status"] = "blocked" }
        }])
        let model = Fixture.merged([studio])
        await model.load()

        studio.source.actions.togglePin(sessionID: Fixture.sessionB)
        clock.now = Fixture.t0.addingTimeInterval(10)
        studio.source.actions.togglePin(sessionID: Fixture.sessionP6)
        clock.now = Fixture.t0.addingTimeInterval(20)
        studio.source.actions.togglePin(sessionID: Fixture.sessionA)

        let host = Fixture.studio.storedValue
        #expect(Self.panes(model) == ["\(host)/w1:pB", "\(host)/w1:p6", "\(host)/w1:pA"])
        #expect(model.pinnedTabs(in: .chats).allSatisfy { $0.pinnedAt != nil })
    }

    @Test("取消釘選後離開該組;再釘一次排最後")
    func unpinThenPinAgainGoesLast() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let model = Fixture.merged([studio])
        await model.load()
        let host = Fixture.studio.storedValue

        studio.source.actions.togglePin(sessionID: Fixture.sessionB)
        clock.now = Fixture.t0.addingTimeInterval(10)
        studio.source.actions.togglePin(sessionID: Fixture.sessionA)
        studio.source.actions.togglePin(sessionID: Fixture.sessionB)
        #expect(Self.panes(model) == ["\(host)/w1:pA"])

        clock.now = Fixture.t0.addingTimeInterval(20)
        studio.source.actions.togglePin(sessionID: Fixture.sessionB)
        #expect(Self.panes(model) == ["\(host)/w1:pA", "\(host)/w1:pB"])
    }

    @Test("不受目前主機篩選影響:別台主機的釘選仍在")
    func ignoresCurrentHostFilter() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let lab = await Fixture.host(Fixture.lab, name: "Lab", clock: clock)
        let model = Fixture.merged([studio, lab])
        await model.load()

        lab.source.actions.togglePin(sessionID: Fixture.sessionP6)
        clock.now = Fixture.t0.addingTimeInterval(5)
        studio.source.actions.togglePin(sessionID: Fixture.sessionP6)

        let expected = ["\(Fixture.lab.storedValue)/w1:p6", "\(Fixture.studio.storedValue)/w1:p6"]
        #expect(Self.panes(model) == expected)
        model.currentHost = Fixture.studio
        #expect(Self.panes(model) == expected)
        model.currentHost = Fixture.lab
        #expect(Self.panes(model) == expected)
    }

    @Test("搜尋仍會篩選已釘選組")
    func searchFiltersPinned() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let model = Fixture.merged([studio])
        await model.load()
        studio.source.actions.togglePin(sessionID: Fixture.sessionA)
        studio.source.actions.togglePin(sessionID: Fixture.sessionB)
        #expect(model.pinnedTabs(in: .chats).count == 2)

        model.query = "zzz-no-such-chat"
        #expect(model.pinnedTabs(in: .chats).isEmpty)
    }

    @Test("列內容帶釘選旗標,VoiceOver 念出「已釘選」")
    func rowAnnouncesPinned() async throws {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let model = Fixture.merged([studio])
        await model.load()
        studio.source.actions.togglePin(sessionID: Fixture.sessionA)

        let pinned = try model.pinnedTabs(in: .chats).element(at: 0)
        #expect(ChatRowContent(tab: pinned).isPinned)
        #expect(ChatRowView.accessibilityText(pinned).contains("Pinned"))
        let other = model.spacesSections(in: .chats).flatMap(\.tabs).first { $0.pinnedAt == nil }!
        #expect(!ChatRowContent(tab: other).isPinned)
        #expect(!ChatRowView.accessibilityText(other).contains("Pinned"))
    }

    @Test("被釘選的聊天關閉(從快照消失)後自動離開釘選組")
    func removedWhenChatDisappears() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let model = Fixture.merged([studio])
        await model.load()
        studio.source.actions.togglePin(sessionID: Fixture.sessionA)
        studio.source.actions.togglePin(sessionID: Fixture.sessionB)
        let snapshot = try! #require(studio.source.list.snapshot)

        func pinnedPanes(_ snapshot: HostSnapshot) -> [String] {
            var source = AgentListProjection.Source(host: Fixture.studio, label: nil, snapshot: snapshot, previews: [:])
            source.preferences = studio.source.actions.preferences
            let tabs = AgentListProjection.allSpacesSections(sources: [source], visible: []).flatMap(\.tabs)
            return AgentListProjection.pinnedTabs(from: tabs).compactMap { $0.agent?.paneID }
        }
        #expect(pinnedPanes(snapshot) == ["w1:pA", "w1:pB"])

        var closed = snapshot
        closed.agents.removeAll { $0.paneID == "w1:pB" }
        closed.panes.removeAll { $0.id == "w1:pB" }
        #expect(pinnedPanes(closed) == ["w1:pA"])
    }

    @Test("釘選且需要你的聊天只出現在已釘選組,不在排序列表")
    func pinnedBlockedChatAppearsOnlyInPinnedGroup() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock, snapshots: [{
            SnapshotEdit.agent("w1:p6", in: &$0) { $0["agent_status"] = "blocked" }
        }])
        let model = Fixture.merged([studio])
        await model.load()
        model.needsYou.apply(.init(hosts: [.init(host: Fixture.studio, blocked: [.init(paneID: "w1:p6", isMuted: false)])], current: []))
        #expect(model.chatRows(in: .chats).first?.agent?.paneID == "w1:p6", "未釘選時需要你的排在列表最前(確認測試不是恆真)")
        studio.source.actions.togglePin(sessionID: Fixture.sessionP6)

        #expect(!model.chatRows(in: .chats).contains { $0.agent?.paneID == "w1:p6" }, "釘選後不在排序列表")
        #expect(Self.panes(model) == ["\(Fixture.studio.storedValue)/w1:p6"])
    }

    @Test("多聊天 Tab:部分已釘不算已釘選,補釘其餘後以最晚的釘選時間為準;沒有聊天的 Tab 不能釘")
    func multiChatTabPinRules() {
        let t = Fixture.t0
        var preferences = ChatPreferences()
        preferences.pinned = ["a": t, "b": t.addingTimeInterval(5)]
        #expect(AgentListProjection.pinnedAt(of: ["a", "b", "c"], in: preferences) == nil, "有聊天沒釘就不算")
        #expect(AgentListProjection.pinnedAt(of: ["a", "b"], in: preferences) == t.addingTimeInterval(5), "取最晚")
        #expect(AgentListProjection.pinnedAt(of: [], in: preferences) == nil, "沒有 session 的 Tab 不能釘")
    }

    @Test("多聊天 Tab 的動作:部分已釘再按 Pin 補釘其餘(已釘的保留時間),全釘後再按取消全部")
    func multiChatTabToggle() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let actions = studio.source.actions
        actions.togglePin(sessionID: "a")
        clock.now = Fixture.t0.addingTimeInterval(10)
        #expect(!actions.arePinned(sessionIDs: ["a", "b"]))
        actions.togglePin(sessionIDs: ["a", "b"])
        #expect(actions.arePinned(sessionIDs: ["a", "b"]))
        #expect(actions.preferences.pinned["a"] == Fixture.t0, "已釘的保留原時間")
        #expect(actions.preferences.pinned["b"] == Fixture.t0.addingTimeInterval(10))
        actions.togglePin(sessionIDs: ["a", "b"])
        #expect(actions.preferences.pinned.isEmpty)
    }
}
