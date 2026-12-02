import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Synchronization
import Testing

/// 手機核准的畫面 model(#762):唯讀與離線不能答、被 TUI 先答時卡片更新、逾時退回畫面、只看能力不看 Agent 種類。
@MainActor
@Suite("Agent 請求 model", .timeLimit(.minutes(1)))
struct AgentRequestsModelTests {
    /// 腳本化的主機服務:能力、唯讀與推送都由測試控制。
    final class FakeHost: AgentRequestHosting {
        let features: [String]
        let readOnly: Bool
        let subscribeError: (any Error)?
        let answerError: Mutex<(any Error)?>
        let answers = Mutex<[(id: String, choice: PermissionChoice)]>([])
        let subscriptions = Mutex<Int>(0)
        private let continuation = Mutex<AsyncThrowingStream<AgentRequestUpdate, any Error>.Continuation?>(nil)

        init(features: [String] = ["agent_requests"], readOnly: Bool = false, subscribeError: (any Error)? = nil, answerError: (any Error)? = nil) {
            self.features = features
            self.readOnly = readOnly
            self.subscribeError = subscribeError
            self.answerError = Mutex(answerError)
        }

        func hostFeatures() async throws -> [String] { features }
        func isReadOnlyDevice() async throws -> Bool { readOnly }

        func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
            if let subscribeError {
                subscriptions.withLock { $0 += 1 }
                throw subscribeError
            }
            let (stream, continuation) = AsyncThrowingStream<AgentRequestUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscriptions.withLock { $0 += 1 }
            return stream
        }

        func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws {
            answers.withLock { $0.append((agentRequestID, choice)) }
            if let error = answerError.withLock({ $0 }) { throw error }
        }

        func push(_ update: AgentRequestUpdate) { continuation.withLock { $0 }?.yield(update) }
        func end(throwing error: (any Error)? = nil) { continuation.withLock { $0 }?.finish(throwing: error) }
    }


    /// 條件不再成立或約 5 秒後返回(不無限等待;沒成立由後面的 #expect 判失敗)。
    private static func waitWhile(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<500 where condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func permission(_ id: String, pane: String = "w1:p6") -> HostServiceProtocol.AgentRequest {
        AgentRequestBoardTests.permission(id, pane: pane)
    }

    /// 開始觀察並等到訂閱的第一份清單套用完。
    private static func startObserving(_ model: AgentRequestsModel, host: FakeHost, pending: [HostServiceProtocol.AgentRequest] = []) async -> Task<Void, Never> {
        let observing = Task { await model.observe() }
        await Self.waitWhile { host.subscriptions.withLock({ $0 }) == 0 }
        host.push(.snapshot(pending))
        await Self.waitWhile { !model.isLive }
        return observing
    }

    @Test("推來權限請求:那個 Pane 有等待中的卡,畫面讀出的核准提示隱藏")
    func openedShowsCardAndHidesScreenPrompt() async {
        let host = FakeHost()
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host)

        host.push(.opened(Self.permission("a")))
        await Self.waitWhile { model.card(forPane: "w1:p6") == nil }

        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        #expect(model.suppressesScreenPrompt(paneID: "w1:p6"))
        #expect(!model.suppressesScreenPrompt(paneID: "w1:p7"))
        observing.cancel()
    }

    @Test("答:送出選擇、卡片標成已回答")
    func answerSendsAndMarksAnswered() async {
        let host = FakeHost()
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(outcome == .sent)
        #expect(host.answers.withLock { $0.map(\.id) } == ["a"])
        #expect(host.answers.withLock { $0.first?.choice } == .allowOnce)
        #expect(model.card(forPane: "w1:p6")?.resolution == .answered)
        observing.cancel()
    }

    @Test("唯讀裝置不能答:不送出,卡片仍在等")
    func readOnlyCannotAnswer() async {
        let host = FakeHost(readOnly: true)
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(model.availability == .readOnly)
        #expect(outcome == .blocked(.readOnly))
        #expect(host.answers.withLock { $0.isEmpty })
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        observing.cancel()
    }

    @Test("離線不能答:串流中斷後不送出也不排隊")
    func offlineCannotAnswer() async {
        let host = FakeHost()
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        host.end(throwing: HostServiceError.connectionLost)
        await observing.value
        let outcome = await model.answer(.deny, forPane: "w1:p6")

        #expect(!model.isOnline)
        #expect(model.availability == .offline)
        #expect(outcome == .blocked(.offline))
        #expect(host.answers.withLock { $0.isEmpty })
    }

    @Test("連不上就訂閱失敗:標成離線")
    func subscribeFailureMarksOffline() async {
        let host = FakeHost(subscribeError: HostServiceError.unreachable)
        let model = AgentRequestsModel(host: host)

        await model.observe()

        #expect(!model.isOnline)
        #expect(model.availability == .offline)
    }

    @Test("主機服務沒宣告 agent_requests:不訂閱、沒有卡、畫面讀出的提示照舊")
    func unsupportedHostHasNoCards() async {
        let host = FakeHost(features: ["herdr_theme"])
        let model = AgentRequestsModel(host: host)

        await model.observe()

        #expect(model.availability == .unsupported)
        #expect(host.subscriptions.withLock { $0 } == 0)
        #expect(model.card(forPane: "w1:p6") == nil)
        #expect(!model.suppressesScreenPrompt(paneID: "w1:p6"))
    }

    @Test("被 TUI 先答:同一張卡更新、不再能答、也不隱藏畫面提示")
    func answeredOnTerminalUpdatesCard() async {
        let host = FakeHost()
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        host.push(.closed(id: "a", outcome: .answeredOnTerminal))
        await Self.waitWhile { model.card(forPane: "w1:p6")?.isAwaiting != false }
        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(model.card(forPane: "w1:p6")?.resolution == .answeredOnTerminal)
        #expect(outcome == .ended)
        #expect(host.answers.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("逾時:卡片結束並退回看畫面(畫面讀出的提示接手)")
    func timeoutFallsBackToScreen() async {
        let host = FakeHost()
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        host.push(.closed(id: "a", outcome: .timedOut))
        await Self.waitWhile { model.card(forPane: "w1:p6")?.isAwaiting != false }

        #expect(model.card(forPane: "w1:p6")?.resolution?.fallsBackToScreen == true)
        #expect(!model.suppressesScreenPrompt(paneID: "w1:p6"))
        observing.cancel()
    }

    @Test("回答時請求已結束(被別處答掉):不當成成功;之後的結束通知以主機為準")
    func answerRacingTerminalIsEnded() async {
        let host = FakeHost(answerError: AgentRequestError.gone)
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")
        #expect(outcome == .ended)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == false)

        host.push(.closed(id: "a", outcome: .answeredOnTerminal))
        await Self.waitWhile { model.card(forPane: "w1:p6")?.resolution != .answeredOnTerminal }
        observing.cancel()
    }

    @Test("回答被主機拒絕唯讀:之後都是唯讀")
    func answerRejectedAsReadOnlyLatches() async {
        let host = FakeHost(answerError: HostServiceError.readOnlyDevice)
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.deny, forPane: "w1:p6")

        #expect(outcome == .failed)
        #expect(model.isReadOnly)
        #expect(model.availability == .readOnly)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        observing.cancel()
    }

    @Test("回答時連線斷了:標成離線、卡片仍在等,不自動重送")
    func answerConnectionLostGoesOffline() async {
        let host = FakeHost(answerError: HostServiceError.connectionLost)
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(outcome == .failed)
        #expect(!model.isOnline)
        #expect(host.answers.withLock { $0.count } == 1)
        observing.cancel()
    }

    @Test("沒有那個 Pane 的卡:不送出")
    func noCardNothingSent() async {
        let host = FakeHost()
        let model = AgentRequestsModel(host: host)
        let observing = await Self.startObserving(model, host: host)

        let outcome = await model.answer(.allowOnce, forPane: "w9:p9")

        #expect(outcome == .ended)
        #expect(host.answers.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("run:串流中斷後等一下重新訂閱,新的清單取代舊的")
    func runResubscribesAfterDrop() async {
        let host = FakeHost()
        let model = AgentRequestsModel(host: host)
        let slept = Mutex(0)
        let running = Task { await model.run(sleep: { _ in slept.withLock { $0 += 1 } }) }
        await Self.waitWhile { host.subscriptions.withLock({ $0 }) < 1 }
        host.push(.snapshot([Self.permission("a")]))
        await Self.waitWhile { model.card(forPane: "w1:p6") == nil }

        host.end(throwing: HostServiceError.connectionLost)
        await Self.waitWhile { host.subscriptions.withLock({ $0 }) < 2 }
        host.push(.snapshot([]))
        await Self.waitWhile { model.card(forPane: "w1:p6")?.isAwaiting != false }

        #expect(slept.withLock { $0 } >= 1)
        #expect(model.card(forPane: "w1:p6")?.resolution == .gone)
        running.cancel()
    }
}
