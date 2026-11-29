import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// #713:重新連線時作答的送鍵要查清楚。
/// 假連線扮演「送鍵卡住」(`hold`,通道還在重撥)與「送鍵失敗」(連線中斷),
/// 畫面要在期限內說明、讓使用者重試;結果(只有種類與代碼)寫進操作記錄。
/// 畫面是以 `SnapshotEdit` 為底改的 fixture(`PaneScreens.text("claude-bash")` 是依規格手寫的畫面),沒有新的真主機錄製。
@MainActor
@Suite("作答送鍵與送達(#713)")
struct AnswerSendDeliveryTests {
    static let paneID = ConversationSendExpectationTests.paneID
    nonisolated static let t0 = Date(timeIntervalSince1970: 1_794_614_400)

    final class ClockBox: @unchecked Sendable {
        private let lock = NSLock()
        private var offset: TimeInterval = 0
        var now: Date { lock.withLock { AnswerSendDeliveryTests.t0.addingTimeInterval(offset) } }
        func advance(_ seconds: TimeInterval) { lock.withLock { offset += seconds } }
    }

    struct Setup {
        let connection: FakeHostConnection
        let model: ConversationModel
        let clock: ClockBox
        let sink: RecordingDiagnosticSink
        let events: DiagnosticEvents
    }

    static func opened(sleeper: RecordingSleeper = RecordingSleeper()) async throws -> Setup {
        let connection = FakeHostConnection()
        await connection.setChecksSendExpectations(true)
        let clock = ClockBox()
        let sink = RecordingDiagnosticSink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in }, clock: { t0 })
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: paneID,
            knownSessionID: ConversationSendExpectationTests.session, cache: InMemoryConversationCache(),
            clock: ConversationClock(now: { clock.now }), links: .init(diagnosticEvents: events), sleep: sleeper.sleep)
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("blocked"))
        await connection.expect(.paneRead, wire: ConversationSendExpectationTests.paneRead(text: PaneScreens.text("claude-bash")))
        await model.poll()
        _ = try #require(model.prompt)
        return Setup(connection: connection, model: model, clock: clock, sink: sink, events: events)
    }

    static func recorded(_ setup: Setup) async -> [String] {
        await setup.events.flush()
        return setup.sink.entries.compactMap { entry -> String? in
            guard case .event(let record) = entry, record.category == "answer" else { return nil }
            return [record.code, record.reason].compactMap { $0 }.joined(separator: ":")
        }
    }

    static let keysOK = Data(#"{"id":"purrdr:pane.send_keys","result":{"type":"ok"}}"#.utf8)

    // MARK: 送鍵卡住(重新連線中)

    @Test("送鍵卡住(通道還在重撥):8 秒內就解鎖並說明可能沒送到,不等連線層的 20 秒")
    func stuckSendReportsWithinDeadline() async throws {
        let sleeper = RecordingSleeper { $0 == .seconds(8) }
        let setup = try await Self.opened(sleeper: sleeper)
        await setup.connection.hold("pane.send_keys")
        await setup.connection.expect(.sendKeys, wire: Self.keysOK)
        let option = try #require(setup.model.prompt?.options.first)

        let task = Task { await setup.model.answer(.option(option)) }
        for _ in 0..<400 where await setup.connection.heldCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        for _ in 0..<100 where setup.model.answerInFlight != nil { try await Task.sleep(for: .milliseconds(5)) }

        let inFlight = setup.model.answerInFlight
        let notice = setup.model.answerNotice
        await setup.connection.releaseHeld()
        await task.value
        #expect(inFlight == nil, "送鍵卡住時選項一直鎖著")
        #expect(notice == .mayNotHaveArrived)
        #expect(await Self.recorded(setup) == ["send_timed_out"])
    }

    @Test("對照:送鍵在期限內成功:不會被當成逾時")
    func quickSendIsNotTimedOut() async throws {
        let sleeper = RecordingSleeper()
        let setup = try await Self.opened(sleeper: sleeper)
        await setup.connection.expect(.sendKeys, wire: Self.keysOK)
        let option = try #require(setup.model.prompt?.options.first)

        await setup.model.answer(.option(option))

        #expect(setup.model.answerInFlight == .option(option))
        #expect(setup.model.answerNotice == nil)
    }

    // MARK: 送鍵失敗

    @Test("連線中斷送鍵失敗:立刻解鎖、提示送不出去、重試時再送一次(現有行為不變),記錄 send_failed")
    func connectionLostFailsFastAndRetries() async throws {
        let setup = try await Self.opened()
        await setup.connection.stub(.sendKeys, failure: HostServiceError.connectionLost)
        await setup.connection.expect(.sendKeys, wire: Self.keysOK)
        let option = try #require(setup.model.prompt?.options.first)

        await setup.model.answer(.option(option))

        #expect(setup.model.answerInFlight == nil)
        #expect(setup.model.answerNotice == .sendFailed)
        #expect(await Self.recorded(setup) == ["send_failed"])

        await setup.model.answer(.option(option))
        #expect(setup.model.answerInFlight == .option(option))
        #expect(await setup.connection.typedCalls.filter { $0.hasPrefix("sendKeys") }.count == 2)
    }

    @Test("主機回題目已變:記錄 question_changed")
    func questionChangedIsRecorded() async throws {
        let setup = try await Self.opened()
        await setup.connection.stub(.sendKeys, failure: HostServiceError.paneChanged)
        await setup.connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("blocked"))
        await setup.connection.expect(.paneRead, wire: ConversationSendExpectationTests.paneRead(text: PaneScreens.text("claude-bash")))
        let option = try #require(setup.model.prompt?.options.first)

        await setup.model.answer(.option(option))

        #expect(setup.model.answerNotice == .questionChanged)
        #expect(await Self.recorded(setup) == ["question_changed"])
    }

    // MARK: 送達判定的依據

    @Test("送達:Agent 進入工作中,記錄 delivered:working")
    func deliveredByWorking() async throws {
        let setup = try await Self.opened()
        await setup.connection.expect(.sendKeys, wire: Self.keysOK)
        let option = try #require(setup.model.prompt?.options.first)
        await setup.model.answer(.option(option))
        await setup.connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("working"))

        await setup.model.poll()

        #expect(setup.model.lastAnswer != nil)
        #expect(await Self.recorded(setup) == ["delivered:working"])
    }

    @Test("送出後同一題超過期限仍在:記錄 may_not_have_arrived")
    func deadlineIsRecorded() async throws {
        let setup = try await Self.opened()
        await setup.connection.expect(.sendKeys, wire: Self.keysOK)
        let option = try #require(setup.model.prompt?.options.first)
        await setup.model.answer(.option(option))
        setup.clock.advance(AnswerFlow.deadline + 1)
        await setup.connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("blocked"))
        await setup.connection.expect(.paneRead, wire: ConversationSendExpectationTests.paneRead(text: PaneScreens.text("claude-bash")))

        await setup.model.poll()

        #expect(setup.model.answerNotice == .mayNotHaveArrived)
        #expect(await Self.recorded(setup) == ["may_not_have_arrived"])
    }
}
