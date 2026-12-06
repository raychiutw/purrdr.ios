import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 聊天畫面「另有 N 個 Agent 等你」(#893):數量只算同主機其他 Pane 還在等的請求,回答後移除。
@MainActor
@Suite("另有 Agent 等你", .timeLimit(.minutes(1)))
struct OtherAgentsWaitingTests {
    private typealias FakeHost = AgentRequestsModelTests.FakeHost

    private static func question(_ id: String, pane: String) -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: id, kind: .question, paneId: pane, sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Q", options: [.init(label: "甲")], multiSelect: false)], discussAvailable: nil))
    }

    private static func waitWhile(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<500 where condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func ready(
        host: FakeHost = FakeHost(), pending: [HostServiceProtocol.AgentRequest]
    ) async -> (AgentRequestsModel, FakeHost, Task<Void, Never>) {
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        await waitWhile { host.subscriptions.withLock({ $0 }) == 0 }
        host.push(.snapshot(pending))
        await waitWhile { !model.isLive }
        return (model, host, observing)
    }

    @Test("沒有其他 Agent 在等:數量 0、不顯示")
    func noneWaiting() async {
        let (model, _, observing) = await Self.ready(pending: [AgentRequestBoardTests.permission("a", pane: "w1:p1")])

        #expect(model.otherAwaitingCount(excludingPane: "w1:p1") == 0)
        #expect(model.otherAwaitingCards(excludingPane: "w1:p1").isEmpty)
        observing.cancel()
    }

    @Test("數量只算其他 Pane 還在等的核准與提問,不含自己這個 Pane")
    func countsOtherPanes() async {
        let (model, _, observing) = await Self.ready(pending: [
            AgentRequestBoardTests.permission("a", pane: "w1:p1"),
            AgentRequestBoardTests.permission("b", pane: "w1:p2"),
            Self.question("c", pane: "w2:p1"),
        ])

        #expect(model.otherAwaitingCount(excludingPane: "w1:p1") == 2)
        #expect(model.otherAwaitingCards(excludingPane: "w1:p1").map(\.id) == ["b", "c"])
        observing.cancel()
    }

    @Test("已結束的請求不算(被電腦先答)")
    func resolvedNotCounted() async {
        let (model, host, observing) = await Self.ready(pending: [AgentRequestBoardTests.permission("b", pane: "w1:p2")])

        host.push(.closed(id: "b", outcome: .answeredOnTerminal))
        await Self.waitWhile { model.otherAwaitingCount(excludingPane: "w1:p1") != 0 }

        #expect(model.otherAwaitingCount(excludingPane: "w1:p1") == 0)
        observing.cancel()
    }

    @Test("就地回答核准後數量減一")
    func answeringPermissionRemoves() async {
        let (model, host, observing) = await Self.ready(pending: [
            AgentRequestBoardTests.permission("b", pane: "w1:p2"),
            AgentRequestBoardTests.permission("c", pane: "w1:p3"),
        ])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p2")

        #expect(outcome == .sent)
        #expect(host.answers.withLock { $0.map(\.id) } == ["b"])
        #expect(model.otherAwaitingCount(excludingPane: "w1:p1") == 1)
        #expect(model.otherAwaitingCards(excludingPane: "w1:p1").map(\.id) == ["c"])
        observing.cancel()
    }

    @Test("就地回答提問後數量減一")
    func answeringQuestionRemoves() async {
        let (model, _, observing) = await Self.ready(pending: [Self.question("q", pane: "w2:p1")])

        let outcome = await model.answerQuestion(.answer, answers: [.init(selected: ["甲"])], forRequest: "q")

        #expect(outcome == .adopted)
        #expect(model.otherAwaitingCount(excludingPane: "w1:p1") == 0)
        observing.cancel()
    }

    @Test("同一個其他 Pane 有兩張卡:只算 1 個 Agent,卡片仍是兩張")
    func samePaneCountsOnce() async {
        let (model, _, observing) = await Self.ready(pending: [
            AgentRequestBoardTests.permission("b1", pane: "w1:p2"),
            Self.question("b2", pane: "w1:p2"),
        ])

        #expect(model.otherAwaitingCards(excludingPane: "w1:p1").count == 2)
        #expect(model.otherAwaitingCount(excludingPane: "w1:p1") == 1)
        observing.cancel()
    }

    @Test("唯讀裝置:答不了,所以不顯示列(說明只在頂部橫幅)")
    func readOnlyShowsNothing() async {
        let (model, _, observing) = await Self.ready(
            host: FakeHost(readOnly: true), pending: [AgentRequestBoardTests.permission("b", pane: "w1:p2")])

        #expect(model.availability == .readOnly)
        #expect(model.otherAwaitingCards(excludingPane: "w1:p1").isEmpty)
        #expect(model.otherAwaitingCount(excludingPane: "w1:p1") == 0)
        observing.cancel()
    }

    // 「主機服務不支援」不另測:不支援時 observe 不會訂閱、看板永遠是空的,
    // 拿掉 guard 測試也不會變紅(恆真);唯讀才是 guard 真正擋得到的情況(上一條)。

    private static func snapshot(tabLabel: String?) -> HostSnapshot {
        HostSnapshot(
            version: "0.9.5", workspaces: [Workspace(id: "w2", number: 2, label: "weather-app")],
            agents: [Agent(paneID: "w2:p1", workspaceID: "w2", kind: "claude", status: .blocked, tabID: "w2:t1")],
            tabs: [Tab(id: "w2:t1", workspaceID: "w2", number: 1, label: tabLabel)],
            panes: [Pane(id: "w2:p1", workspaceID: "w2", tabID: "w2:t1")])
    }

    @Test("卡片標示:workspace · Tab 名稱(沿用聊天列規則),沒名稱是「Tab N」,查不到是 nil")
    func paneLabelFollowsChatRowRule() {
        #expect(AgentListProjection.paneLabel(paneID: "w2:p1", in: Self.snapshot(tabLabel: "修天氣")) == "weather-app · 修天氣")
        #expect(AgentListProjection.paneLabel(paneID: "w2:p1", in: Self.snapshot(tabLabel: "1")) == "weather-app · Tab 1")
        #expect(AgentListProjection.paneLabel(paneID: "w9:p9", in: Self.snapshot(tabLabel: "修天氣")) == nil)
    }

    @Test("查不到名稱時顯示白話的「Agent」,不露出 Pane ID(沒有快照時也一樣)")
    func unknownPaneLabelIsPlainWord() {
        let missing = AgentListProjection.displayLabel(paneID: "w9:p9", in: Self.snapshot(tabLabel: "修天氣"))
        let noSnapshot = AgentListProjection.displayLabel(paneID: "w9:p9", in: nil)

        #expect(!missing.contains("w9:p9"))
        #expect(!noSnapshot.contains("w9:p9"))
        #expect(missing == String(localized: "Agent"))
        #expect(AgentListProjection.displayLabel(paneID: "w2:p1", in: Self.snapshot(tabLabel: "修天氣")) == "weather-app · 修天氣")
    }
}
