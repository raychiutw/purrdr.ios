import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 冪等送出(#892、purrdr.host#133):`agent.prompt`／`agent.start` 帶送出識別碼,主機先回 `request.accepted`(已送達)再回結果;
/// 斷線後用同一個識別碼以指數退避自動重送,主機認得識別碼,Agent 只收到一次。
@Suite("冪等送出")
struct IdempotentSendTests {
    static let paneID = "w1:p6"
    static let claude = Agent(paneID: paneID, workspaceID: "w1", kind: "claude", status: .idle)

    /// 照主機服務規則的假主機:同一個識別碼只交給 Agent 一次;重送回 `repeated: true` 與第一次的結果。
    final class IdempotentHost: Sendable {
        private struct State {
            var executedKeys: [String] = []
            var agentReceived: [String] = []
        }

        private let state = Mutex(State())

        /// Agent 實際收到的文字(每個識別碼一次)。
        var agentReceived: [String] { state.withLock { $0.agentReceived } }

        func handle(_ message: HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage] {
            guard case .agentPrompt(let request) = message else { return [] }
            let result = HostServiceProtocol.ServerMessage.agentPromptResult(.init(requestId: request.requestId, delivery: "submitted"))
            guard let key = request.idempotencyKey else {
                state.withLock { $0.agentReceived.append(request.text) }
                return [result]
            }
            let repeated = state.withLock { state -> Bool in
                if state.executedKeys.contains(key) { return true }
                state.executedKeys.append(key)
                state.agentReceived.append(request.text)
                return false
            }
            return [.requestAccepted(.init(requestId: request.requestId, idempotencyKey: key, repeated: repeated)), result]
        }
    }

    private static func connection(_ service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    private static func keys(_ service: InMemoryHostService) -> [String?] {
        service.requests(of: "agent.prompt").map { message in
            guard case .agentPrompt(let request) = message else { return nil }
            return request.idempotencyKey
        }
    }

    // MARK: - 退避排程(純邏輯)

    @Test("重送間隔指數拉長:1、2、4、8、16 秒,之後放棄")
    func resendScheduleGrowsExponentially() {
        let schedule = PromptResendSchedule.standard
        let delays = (2...7).map { schedule.delay(beforeAttempt: $0) }
        #expect(delays == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16), nil])
    }

    @Test("重送間隔有上限")
    func resendScheduleIsCapped() {
        let schedule = PromptResendSchedule(initialDelay: .seconds(10), multiplier: 3, maximumDelay: .seconds(30), maximumAttempts: 5)
        #expect((2...6).map { schedule.delay(beforeAttempt: $0) } == [.seconds(10), .seconds(30), .seconds(30), .seconds(30), nil])
    }

    // MARK: - 協定

    @Test("agent.prompt 帶送出識別碼;request.accepted 先到時通知已送達,之後照常收結果")
    func promptCarriesKeyAndReportsAcceptance() async throws {
        let host = IdempotentHost()
        let service = InMemoryHostService(handler: host.handle)
        let accepted = Mutex(0)
        let submission = PromptSubmission(idempotencyKey: "key-1") { accepted.withLock { $0 += 1 } }

        let outcome = await PromptDelivery(client: HerdrClient(connection: Self.connection(service)))
            .send("hi", to: Self.claude, submission: submission)

        #expect(outcome == .delivered)
        #expect(Self.keys(service) == ["key-1"])
        #expect(accepted.withLock { $0 } == 1)
    }

    @Test("agent.start 帶送出識別碼;request.accepted 不會被當成結果")
    func startCarriesKey() async throws {
        let service = InMemoryHostService { message in
            guard case .agentStart(let request) = message else { return [] }
            return [
                .requestAccepted(.init(requestId: request.requestId, idempotencyKey: request.idempotencyKey ?? "", repeated: false)),
                .agentStartResult(.init(requestId: request.requestId, launchPending: false)),
            ]
        }
        let ready = try await HerdrClient(connection: Self.connection(service)).startAgent(
            name: "a", kind: "claude", paneID: Self.paneID, arguments: [], timeout: .seconds(5), idempotencyKey: "start-1")

        #expect(ready)
        let keys = service.requests(of: "agent.start").map { message -> String? in
            guard case .agentStart(let request) = message else { return nil }
            return request.idempotencyKey
        }
        #expect(keys == ["start-1"])
    }

    // MARK: - 斷線後自動重送

    @Test("送出後斷線再重連:用同一個識別碼自動重送,Agent 只收到一次")
    func resendsAfterDisconnectExactlyOnce() async throws {
        let host = IdempotentHost()
        let service = InMemoryHostService(handler: host.handle)
        // 第一次:主機收下(已送達)後連線就斷,結果沒回到手機。
        service.dropAfterAccepting("agent.prompt")
        let sleeper = RecordingSleeper(fires: { _ in true })
        let submission = PromptSubmission(idempotencyKey: "key-drop")

        let outcome = await PromptDelivery(client: HerdrClient(connection: Self.connection(service)), sleep: sleeper.sleep)
            .send("只要一次", to: Self.claude, submission: submission)

        #expect(outcome == .delivered)
        #expect(Self.keys(service) == ["key-drop", "key-drop"])
        #expect(host.agentReceived == ["只要一次"])
        #expect(service.openCount == 2)
        #expect(await sleeper.requested == [.seconds(1)])
    }

    /// 正式的 HTTPS 路徑:期限到只取消等待中的請求,已排進寫入佇列的那一則之後仍會寫出去。
    /// 不讓 Agent 收兩次靠的是重送沿用同一個送出識別碼。
    @Test("期限比寫入先到:晚寫出的那則與重送帶同一個識別碼,Agent 只收到一次")
    func deadlineBeforeWriteResendsWithSameKey() async throws {
        let host = IdempotentHost()
        let service = InMemoryHostService(handler: host.handle)
        let stalled = StalledPromptTransport(base: service)
        let expired = Mutex(false)
        let receivedBeforeRelease = Mutex<Int?>(nil)
        let sleep: Sleep = { duration in
            switch duration {
            // 只有第一次的 28 秒期限到期,而且等寫入卡住之後才到。
            case .seconds(28) where expired.withLock({ state in defer { state = true }; return !state }):
                try await pollWhile { !(await stalled.gate.isStalled) }
            // 第一次重送前的退避:這時卡住的寫入才放行。
            case .seconds(1):
                receivedBeforeRelease.withLock { $0 = service.requests(of: "agent.prompt").count }
                await stalled.gate.release()
            default:
                try await suspendUntilCancelled()
            }
        }
        let connection = HTTPSHostConnection(
            transport: stalled, deviceToken: { "token-ok" }, appVersion: "9.9.9", sleep: sleep, welcomeTimeout: .seconds(3600))

        let outcome = await PromptDelivery(client: HerdrClient(connection: connection), sleep: sleep)
            .send("只要一次", to: Self.claude, submission: PromptSubmission(idempotencyKey: "key-late"))

        #expect(receivedBeforeRelease.withLock { $0 } == 0)
        #expect(outcome == .delivered)
        #expect(Self.keys(service) == ["key-late", "key-late"])
        #expect(host.agentReceived == ["只要一次"])
    }

    @Test("重送進度(#1064):每次退避重送之前通知 onResend,第一次送出與主機收下都不算")
    func resendProgressIsReported() async throws {
        let service = InMemoryHostService { _ in [] }
        service.setOpenFailure(HostServiceError.unreachable)
        let sleeper = RecordingSleeper(fires: { _ in true })
        let resends = Mutex(0)
        let submission = PromptSubmission(idempotencyKey: "key-progress", onResend: { resends.withLock { $0 += 1 } })

        _ = await PromptDelivery(client: HerdrClient(connection: Self.connection(service)), sleep: sleeper.sleep)
            .send("hi", to: Self.claude, submission: submission)

        #expect(resends.withLock { $0 } == 5)
    }

    @Test("一直連不上:依退避排程重試,用完才回報無法確認")
    func givesUpAfterSchedule() async throws {
        let service = InMemoryHostService { _ in [] }
        service.setOpenFailure(HostServiceError.unreachable)
        let sleeper = RecordingSleeper(fires: { _ in true })

        let outcome = await PromptDelivery(client: HerdrClient(connection: Self.connection(service)), sleep: sleeper.sleep)
            .send("hi", to: Self.claude, submission: PromptSubmission(idempotencyKey: "key-x"))

        #expect(outcome == .unconfirmed(.connectionLost))
        #expect(await sleeper.requested == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16)])
    }

    @Test("沒有識別碼:連線層失敗照舊不重送")
    func noKeyNeverResends() async throws {
        let service = InMemoryHostService { _ in [] }
        service.setOpenFailure(HostServiceError.unreachable)
        let sleeper = RecordingSleeper(fires: { _ in true })

        let outcome = await PromptDelivery(client: HerdrClient(connection: Self.connection(service)), sleep: sleeper.sleep)
            .send("hi", to: Self.claude)

        #expect(outcome == .unconfirmed(.connectionLost))
        #expect(await sleeper.requested.isEmpty)
    }

    @Test("herdr 拒絕不重送")
    func herdrRejectionIsNotResent() async throws {
        let service = InMemoryHostService { _ in [] }
        service.fail("agent.prompt", code: .herdrError, message: "nope", herdrCode: "pane_not_found")
        let sleeper = RecordingSleeper(fires: { _ in true })

        let outcome = await PromptDelivery(client: HerdrClient(connection: Self.connection(service)), sleep: sleeper.sleep)
            .send("hi", to: Self.claude, submission: PromptSubmission(idempotencyKey: "k"))

        #expect(outcome == .rejected(message: "nope"))
        #expect(service.requests(of: "agent.prompt").count == 1)
        #expect(await sleeper.requested.isEmpty)
    }

    @Test("主機服務重啟前沒做完(request_interrupted):不自動重送,回報主機重啟")
    func interruptedIsNotResent() async throws {
        let service = InMemoryHostService { _ in [] }
        service.fail("agent.prompt", code: .requestInterrupted)
        let sleeper = RecordingSleeper(fires: { _ in true })

        let outcome = await PromptDelivery(client: HerdrClient(connection: Self.connection(service)), sleep: sleeper.sleep)
            .send("hi", to: Self.claude, submission: PromptSubmission(idempotencyKey: "k"))

        #expect(outcome == .unconfirmed(.hostRestarted))
        #expect(service.requests(of: "agent.prompt").count == 1)
    }
}

/// 第一則 `agent.prompt` 的寫入卡住,直到放行(請求已排進寫入佇列、還沒寫出去)。
private final class StalledPromptTransport: HostServiceTransport {
    actor Gate {
        private(set) var isStalled = false
        private var released = false
        private var waiter: CheckedContinuation<Void, Never>?

        func pass() async {
            guard !released, !isStalled else { return }
            isStalled = true
            await withCheckedContinuation { waiter = $0 }
        }

        func release() {
            released = true
            waiter?.resume()
            waiter = nil
        }
    }

    private final class Session: WebSocketSession {
        let base: any WebSocketSession
        let gate: Gate

        init(base: any WebSocketSession, gate: Gate) {
            self.base = base
            self.gate = gate
        }

        func send(_ text: String) async throws {
            if text.contains("agent.prompt") { await gate.pass() }
            try await base.send(text)
        }

        func receive() async throws -> WebSocketMessage { try await base.receive() }
        func sendPing() async throws { try await base.sendPing() }
        func close() async { await base.close() }
    }

    let base: InMemoryHostService
    let gate = Gate()

    init(base: InMemoryHostService) {
        self.base = base
    }

    func open(bearerToken: String) async throws -> any WebSocketSession {
        Session(base: try await base.open(bearerToken: bearerToken), gate: gate)
    }
}
