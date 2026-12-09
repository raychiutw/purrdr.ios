#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrNotificationContent
import PurrdrTestSupport
import Testing

/// 使用者選最多 3 筆即時動態(#1228、ADR-0032):加入、移除、第 4 筆替換、自動移除、空清單、說明提示只一次。
@MainActor
@Suite("即時動態的選擇")
struct LiveActivitySelectionTests {
    static func choice(_ tab: String, host: String = "h1") -> LiveActivityChoice {
        LiveActivityChoice(host: host, tab: tab, title: "Tab \(tab)")
    }

    @Test("最多 3 筆:第 4 筆不加入、回報已滿")
    func capsAtThree() {
        let selection = LiveActivitySelection()
        #expect(selection.add(Self.choice("a")) == .added)
        #expect(selection.add(Self.choice("b")) == .added)
        #expect(selection.add(Self.choice("c")) == .added)
        #expect(selection.isFull)
        #expect(selection.add(Self.choice("d")) == .full)
        #expect(selection.choices.map(\.tab) == ["a", "b", "c"])
    }

    @Test("同一個聊天(主機加 Tab)不重複加入;不同主機的同名 Tab 是不同聊天")
    func deduplicates() {
        let selection = LiveActivitySelection()
        selection.add(Self.choice("a"))
        #expect(selection.add(LiveActivityChoice(host: "h1", tab: "a", title: "改過名")) == .alreadyChosen)
        #expect(selection.add(Self.choice("a", host: "h2")) == .added)
        #expect(selection.choices.count == 2)
    }

    @Test("移除後可再加;移除不在清單的不動")
    func removeFreesASlot() {
        let selection = LiveActivitySelection()
        for tab in ["a", "b", "c"] { selection.add(Self.choice(tab)) }
        selection.remove(Self.choice("zzz"))
        #expect(selection.choices.count == 3)
        selection.remove(Self.choice("b"))
        #expect(selection.add(Self.choice("d")) == .added)
        #expect(selection.choices.map(\.tab) == ["a", "c", "d"])
    }

    @Test("滿了換掉一筆:新的放在被換掉那筆的位置;換不了的情況不動")
    func replaceKeepsPosition() {
        let selection = LiveActivitySelection()
        for tab in ["a", "b", "c"] { selection.add(Self.choice(tab)) }
        #expect(selection.replace(Self.choice("b"), with: Self.choice("d")))
        #expect(selection.choices.map(\.tab) == ["a", "d", "c"])
        #expect(!selection.replace(Self.choice("nope"), with: Self.choice("e")))
        #expect(!selection.replace(Self.choice("a"), with: Self.choice("c")))
        #expect(selection.choices.map(\.tab) == ["a", "d", "c"])
    }

    @Test("聊天關閉:快照裡已沒有的 Tab 自動移除")
    func prunesClosedTabs() {
        let selection = LiveActivitySelection()
        for tab in ["a", "b"] { selection.add(Self.choice(tab)) }
        selection.prune(knownHosts: ["h1"], liveTabs: ["h1": ["a"]])
        #expect(selection.choices.map(\.tab) == ["a"])
    }

    @Test("主機刪除:那台主機的選擇全部移除")
    func prunesDeletedHost() {
        let selection = LiveActivitySelection()
        selection.add(Self.choice("a", host: "h1"))
        selection.add(Self.choice("a", host: "h2"))
        selection.prune(knownHosts: ["h2"], liveTabs: [:])
        #expect(selection.choices.map(\.host) == ["h2"])
    }

    @Test("沒有快照的主機(離線、剛啟動):選擇保留,免得暫時連不上就被清掉")
    func keepsChoicesWhenHostHasNoSnapshot() {
        let selection = LiveActivitySelection()
        selection.add(Self.choice("a", host: "h1"))
        selection.prune(knownHosts: ["h1"], liveTabs: [:])
        #expect(selection.choices.count == 1)
        selection.prune(knownHosts: ["h1"], liveTabs: ["h1": []])
        #expect(selection.choices.isEmpty)
    }

    @Test("存本機:重新建立後還在;存檔裡超過 3 筆或重複的丟掉")
    func persistsAndSanitizes() {
        let store = InMemoryLiveActivityChoiceStore()
        let first = LiveActivitySelection(store: store)
        first.add(Self.choice("a"))
        first.add(Self.choice("b"))
        #expect(LiveActivitySelection(store: store).choices.map(\.tab) == ["a", "b"])

        let crowded = InMemoryLiveActivityChoiceStore(LiveActivityChoices(items: ["a", "a", "b", "c", "d"].map { Self.choice($0) }))
        #expect(LiveActivitySelection(store: crowded).choices.map(\.tab) == ["a", "b", "c"])
    }

    @Test("第一次說明提示:有選擇動作後不再出現,重新啟動也一樣;也能直接關掉")
    func hintShowsOnce() {
        let store = InMemoryLiveActivityChoiceStore()
        let selection = LiveActivitySelection(store: store)
        #expect(selection.showsHint)
        selection.acknowledgeHint()
        #expect(!selection.showsHint)
        #expect(!LiveActivitySelection(store: store).showsHint)

        let other = LiveActivitySelection()
        other.add(Self.choice("a"))
        #expect(!other.showsHint)
    }

    @Test("UserDefaults 存放處:來回編碼")
    func userDefaultsRoundTrip() throws {
        let defaults = try #require(UserDefaults(suiteName: "LiveActivitySelectionTests.\(UUID().uuidString)"))
        let store = UserDefaultsLiveActivityChoiceStore(defaults: defaults)
        #expect(store.load() == LiveActivityChoices())
        store.save(LiveActivityChoices(items: [Self.choice("a")], hintAcknowledged: true))
        #expect(store.load().items.map(\.tab) == ["a"])
        #expect(store.load().hintAcknowledged)
    }
}

/// 追蹤器把選擇對回聊天:只顯示選的、空清單沒有卡片、送後台的清單只含有推播配對的主機、舊後台退回自動挑選。
@MainActor
@Suite("即時動態追蹤器依選擇過濾")
struct LiveActivityTrackerSelectionTests {
    static let studio = LiveActivityTrackerTests.studio
    static let hostID = studio.storedValue
    static let hash = String(repeating: "a", count: 64)

    static func agent(_ pane: String, pairing: String = hash, status: AgentStatus = .working) -> LiveActivityAgent {
        LiveActivityAgent(paneID: pane, kind: "claude", status: status, hostName: "Studio", pairing: pairing)
    }

    static func loaded() async -> (MergedAgentListModel, [SpacesTab]) {
        let clock = MarkerClock(UnreadPinnedTests.t0)
        let host = await UnreadPinnedTests.host(studio, clock: clock)
        let merged = UnreadPinnedTests.merged([host])
        await merged.load()
        return (merged, merged.allTabs)
    }

    @Test("allTabs 含所有主機的 Tab,不受目前主機篩選影響")
    func allTabsIgnoresCurrentHost() async {
        let (merged, tabs) = await Self.loaded()
        #expect(!tabs.isEmpty)
        merged.currentHost = HostSelection.host(UUID())
        #expect(merged.allTabs == tabs)
    }

    @Test("選擇對到 Tab 的代表 Agent;找不到的 Tab 略過;沒開通知的主機用 local 配對")
    func resolvesToRepresentativeAgent() async throws {
        let (_, tabs) = await Self.loaded()
        let tab = try #require(tabs.first { $0.agent != nil })
        let pane = try #require(tab.agent?.paneID)
        let choices = [
            LiveActivityChoice(host: Self.hostID, tab: tab.key, title: "x"),
            LiveActivityChoice(host: Self.hostID, tab: "gone", title: "x"),
        ]

        let withPairing = LiveActivityTracker.resolve(choices: choices, tabs: tabs, pairings: [Self.hostID: Self.hash])
        #expect(withPairing == [.init(hostID: Self.hostID, pairing: Self.hash, paneID: pane, hasBackendPairing: true)])

        let without = LiveActivityTracker.resolve(choices: choices, tabs: tabs, pairings: [:])
        #expect(without.first?.pairing == LiveActivityRules.localPairing(hostID: Self.hostID))
        #expect(without.first?.hasBackendPairing == false)
    }

    @Test("沒選任何聊天:一個 Agent 都不留(沒有卡片)")
    func emptySelectionKeepsNothing() {
        #expect(LiveActivityTracker.filter([Self.agent("w1:p1")], to: []).isEmpty)
    }

    @Test("只留選的 Agent;同 pane 編號但別台主機的不算")
    func keepsOnlyChosen() {
        let resolved = [LiveActivityTracker.Resolved(hostID: Self.hostID, pairing: Self.hash, paneID: "w1:p1", hasBackendPairing: true)]
        let kept = LiveActivityTracker.filter(
            [Self.agent("w1:p1"), Self.agent("w1:p2"), Self.agent("w1:p1", pairing: String(repeating: "b", count: 64))], to: resolved)
        #expect(kept.map(\.paneID) == ["w1:p1"])
        #expect(kept.first?.pairing == Self.hash)
    }

    @Test("送後台的清單:只含有推播配對的主機,去重,最多 3 筆")
    func wireItemsSkipLocalAndCap() {
        let resolved = [
            LiveActivityTracker.Resolved(hostID: "h1", pairing: "k1", paneID: "p1", hasBackendPairing: true),
            LiveActivityTracker.Resolved(hostID: "h2", pairing: "local:h2", paneID: "p1", hasBackendPairing: false),
            LiveActivityTracker.Resolved(hostID: "h1", pairing: "k1", paneID: "p1", hasBackendPairing: true),
            LiveActivityTracker.Resolved(hostID: "h1", pairing: "k1", paneID: "p2", hasBackendPairing: true),
        ]
        #expect(LiveActivityTracker.wireItems(from: resolved) == [
            PushActivityListItem(pairing: "k1", agentId: "p1"), PushActivityListItem(pairing: "k1", agentId: "p2"),
        ])
    }

    /// 整合:追蹤器跑起來,選一個聊天,送後台的清單與本機卡片都只含它;關閉聊天後選擇自動移除並重送(空清單)。
    @Test("整合:選了才有卡片、清單送後台;空選擇送空清單;舊後台退回自動挑選")
    func trackerEndToEnd() async throws {
        let (merged, tabs) = await Self.loaded()
        let tab = try #require(tabs.first { $0.agent.map { [.working, .blocked, .done].contains($0.status) } == true })
        let selection = LiveActivitySelection()
        merged.liveActivity = selection
        let controller = FakeLiveActivityController()
        let model = LiveActivityModel(
            controller: controller, snapshot: InMemoryLiveActivitySnapshot(), widgets: FakeWidgetReloader(), now: { 1_800_000_000 },
            selection: selection, activityTokenChanged: { _ in })
        var sent: [[PushActivityListItem]] = []
        let tracker = LiveActivityTracker(
            merged: merged, model: model, pairings: { [Self.hostID: Self.hash] }, knownHosts: { [Self.hostID] },
            activityListChanged: { sent.append($0) })

        tracker.drive(isActive: true)
        await LiveActivityTrackerTests.settle()
        #expect(sent.last == [])
        #expect(controller.applied.isEmpty, "沒選任何聊天不該有卡片")

        let pane = try #require(tab.agent?.paneID)
        selection.add(LiveActivityChoice(host: Self.hostID, tab: tab.key, title: tab.title))
        await LiveActivityTrackerTests.settle()
        #expect(sent.last == [PushActivityListItem(pairing: Self.hash, agentId: pane)])
        let shown = controller.applied.last?.rows.map(\.id)
        #expect(shown == [pane], "只顯示選的那一個聊天,實際是 \(String(describing: shown)),tabs=\(tabs.map { "\($0.key):\(String(describing: $0.agent?.status))" })")

        selection.remove(selection.choices[0])
        await LiveActivityTrackerTests.settle()
        #expect(sent.last == [])

        selection.usesAutomaticPicking = true
        await LiveActivityTrackerTests.settle()
        tracker.drive(isActive: false)
        #expect((controller.applied.last?.rows.count ?? 0) >= 1, "舊後台:退回自動挑選,工作中的 Agent 都在卡片上")
    }
}
#endif
