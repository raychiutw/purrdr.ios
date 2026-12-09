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
        model.pinnedTabs.compactMap { $0.agent.map { "\($0.host.storedValue)/\($0.paneID)" } }
    }

    @Test("沒有釘選時整組是空的")
    func emptyWhenNothingPinned() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let model = Fixture.merged([studio])
        await model.load()
        #expect(model.pinnedTabs.isEmpty)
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
        #expect(model.pinnedTabs.allSatisfy { $0.pinnedAt != nil })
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
        #expect(model.pinnedTabs.count == 2)

        model.query = "zzz-no-such-chat"
        #expect(model.pinnedTabs.isEmpty)
    }

    @Test("列內容帶釘選旗標,VoiceOver 念出「已釘選」")
    func rowAnnouncesPinned() async {
        let clock = MarkerClock(Fixture.t0)
        let studio = await Fixture.host(Fixture.studio, clock: clock)
        let model = Fixture.merged([studio])
        await model.load()
        studio.source.actions.togglePin(sessionID: Fixture.sessionA)

        let pinned = model.pinnedTabs[0]
        #expect(ChatRowContent(tab: pinned).isPinned)
        #expect(ChatRowView.accessibilityText(pinned).contains("Pinned"))
        let other = model.spacesSections.flatMap(\.tabs).first { $0.pinnedAt == nil }!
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
}
