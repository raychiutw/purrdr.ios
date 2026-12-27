import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 冪等送出的畫面層(#892):識別碼在送出管線入口產生、隨離線佇列保存;回音區分「傳送中」與「已送達」;
/// 重試沿用同一個識別碼(主機重啟後才換新的);同一個對話依序送出。
@MainActor
@Suite("冪等送出:聊天與離線佇列")
struct IdempotentSendFeatureTests {
    static let paneID = "w1:p6"
    static let session = "00000000-0000-0000-0000-000000000001"
    nonisolated static let start = Date(timeIntervalSince1970: 1_794_614_400)

    static func snapshot() -> Data {
        Fixtures.modifiedLine("session.snapshot.ndjson") { SnapshotEdit.agent(paneID, in: &$0) { $0["agent_status"] = "idle" } }
    }

    static func opened(lane: SendLane? = nil) async -> (FakeHostConnection, ConversationModel) {
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: paneID,
            knownSessionID: session, cache: InMemoryConversationCache(), clock: ConversationClock(now: { start }),
            links: .init(sendLane: lane))
        await connection.expect(.snapshot, wire: snapshot())
        await model.poll()
        return (connection, model)
    }

    /// 等條件成立(讓出主執行緒給背景 task)。
    static func eventually(_ condition: @MainActor () async -> Bool) async throws -> Bool {
        try await waitUntil(condition)
        return true
    }

    // MARK: - 聊天

    @Test("送出帶送出識別碼;主機收下(結果還沒回)時回音就從「傳送中」變成「已送達」")
    func echoShowsDeliveredOnAcceptance() async throws {
        let (connection, model) = await Self.opened()
        await connection.setAcceptsSubmissions(true)
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await connection.hold("agent.prompt")
        model.draft = "hi"

        let sending = Task { await model.send() }
        #expect(try await Self.eventually { await connection.heldCount == 1 })
        #expect(model.echoes.first?.state == .sent)
        await connection.releaseHeld()
        await sending.value

        let keys = await connection.promptKeys
        #expect(keys.count == 1)
        #expect(keys.first??.isEmpty == false)
        #expect(model.echoes.first?.idempotencyKey == keys.first ?? nil)
    }

    @Test("主機還沒收下:回音維持「傳送中」")
    func echoStaysSendingUntilAccepted() async throws {
        let (connection, model) = await Self.opened()
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await connection.hold("agent.prompt")
        model.draft = "hi"

        let sending = Task { await model.send() }
        #expect(try await Self.eventually { await connection.heldCount == 1 })
        #expect(model.echoes.first?.state == .sending)
        await connection.releaseHeld()
        await sending.value
        #expect(model.echoes.first?.state == .sent)
    }

    @Test("無法確認後重試:沿用同一個送出識別碼(主機認得,不會交給 Agent 兩次)")
    func retryReusesKey() async throws {
        let (connection, model) = await Self.opened()
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, failure: HostServiceError.connectionLost)
        model.draft = "做完了嗎"
        await model.send()
        let echo = try #require(model.echoes.first)
        #expect(echo.state == .failed(.unconfirmed(.connectionLost)))

        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.retry(echoID: echo.id)

        let keys = await connection.promptKeys
        #expect(keys.count == 2)
        #expect(try keys.element(at: 0) != nil)
        #expect(try keys.element(at: 0) == keys.element(at: 1))
    }

    @Test("主機重啟前沒做完:回音說明主機重啟;重試換新的送出識別碼")
    func retryAfterHostRestartUsesNewKey() async throws {
        let (connection, model) = await Self.opened()
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, failure: HerdrError.herdr(code: HerdrError.requestInterruptedCode, message: "restarted"))
        model.draft = "做完了嗎"
        await model.send()
        let echo = try #require(model.echoes.first)
        #expect(echo.state == .failed(.unconfirmed(.hostRestarted)))

        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.retry(echoID: echo.id)

        let keys = await connection.promptKeys
        #expect(keys.count == 2)
        #expect(try keys.element(at: 1) != nil)
        #expect(try keys.element(at: 0) != keys.element(at: 1))
    }

    @Test("斷線後重試遇到對話已變更:回音標記可改送;使用者點選後以新識別碼、新 session 送到目前的對話")
    func redirectToCurrentConversationAfterChange() async throws {
        let (connection, model) = await Self.opened()
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, failure: HostServiceError.connectionLost)
        model.draft = "做完了嗎"
        await model.send()
        let echo = try #require(model.echoes.first)
        #expect(echo.state == .failed(.unconfirmed(.connectionLost)))

        let otherSession = "00000000-0000-0000-0000-0000000000dd"
        let changed = Fixtures.modifiedLine("session.snapshot.ndjson") {
            SnapshotEdit.agent(Self.paneID, in: &$0) {
                $0["agent_status"] = "idle"
                $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": otherSession]
            }
        }
        await connection.expect(.snapshot, wire: changed)
        await model.retry(echoID: echo.id)
        let afterRetry = try #require(model.echoes.first)
        #expect(afterRetry.state == .failed(.unconfirmed(.connectionLost)))
        #expect(afterRetry.offersRedirect)
        #expect(await connection.promptKeys.count == 1)  // 重試被擋下,什麼都沒送

        await connection.expect(.snapshot, wire: changed)
        await model.poll()  // 平常 2 秒一輪:畫面已經讀到目前的對話
        await connection.expect(.snapshot, wire: changed)
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.redirectToCurrentConversation(echoID: echo.id)

        let keys = await connection.promptKeys
        try #require(keys.count == 2)
        #expect(try keys.element(at: 1) != nil)
        #expect(try keys.element(at: 0) != keys.element(at: 1))
        let after = try #require(model.echoes.first)
        #expect(after.state == .sent)
        #expect(after.expectedSession == otherSession)
        #expect(!after.offersRedirect)
    }

    @Test("沒有點「改送到目前的對話」:對話已變更時不會自動把舊訊息送進新對話")
    func noAutomaticRedirect() async throws {
        let (connection, model) = await Self.opened()
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, failure: HostServiceError.connectionLost)
        model.draft = "舊的"
        await model.send()
        let echo = try #require(model.echoes.first)
        let changed = Fixtures.modifiedLine("session.snapshot.ndjson") {
            SnapshotEdit.agent(Self.paneID, in: &$0) {
                $0["agent_session"] = ["source": "herdr:claude", "agent": "claude", "kind": "id", "value": "00000000-0000-0000-0000-0000000000dd"]
            }
        }
        await connection.expect(.snapshot, wire: changed)
        await model.retry(echoID: echo.id)
        #expect(await connection.promptKeys.count == 1)
    }

    // MARK: - 送出管線與離線佇列

    @Test("識別碼在送出管線入口產生,每則不同;步驟改過內容也保留")
    func outgoingPromptHasKey() async {
        let first = OutgoingPrompt(text: "a", paneID: Self.paneID, expectedSession: nil, createdAt: Self.start)
        let second = OutgoingPrompt(text: "a", paneID: Self.paneID, expectedSession: nil, createdAt: Self.start)
        #expect(!first.idempotencyKey.isEmpty)
        #expect(first.idempotencyKey != second.idempotencyKey)

        let pipeline = SendPipeline(steps: [SendStepClosure { prompt, _ in
            var changed = prompt
            changed.text = "改過"
            return .proceed(changed)
        }])
        guard case .proceed(let prepared) = await pipeline.prepare(first) else { Issue.record("被擋下"); return }
        #expect(prepared.idempotencyKey == first.idempotencyKey)
    }

    @Test("排進離線佇列的訊息保存識別碼;重連補送帶同一個識別碼")
    func offlineQueueKeepsKey() async {
        var keys: [String?] = []
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { Self.start }) { _, destination in
            keys.append(destination.idempotencyKey)
            return .delivered
        }
        let prompt = OutgoingPrompt(text: "排隊", paneID: Self.paneID, expectedSession: "s-1", createdAt: Self.start, workspaceID: "w1")
        queue.enqueue(prompt)
        #expect(queue.entries.first?.idempotencyKey == prompt.idempotencyKey)

        await queue.reconcile(with: HostSnapshot(version: "0.9.5", agents: [
            Agent(paneID: Self.paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: "s-1"))
        ]))

        #expect(keys == [prompt.idempotencyKey])
    }

    @Test("離線佇列標「可能已送出」後放回輸入框、原文再送:沿用原識別碼與 session(主機認得就不會送兩次)")
    func putBackMaybeSentKeepsKey() async throws {
        let deliveries = OfflineQueueTests.Deliveries()
        deliveries.outcome = .unconfirmed(.connectionLost)
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { Self.start }, deliver: deliveries.deliver)
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: Self.paneID,
            knownSessionID: Self.session, cache: InMemoryConversationCache(), clock: ConversationClock(now: { Self.start }),
            sendStages: SendStages(offlineQueue: OfflineQueueStep(queue: queue)))
        let prompt = OutgoingPrompt(text: "可能已送出", paneID: Self.paneID, expectedSession: Self.session, createdAt: Self.start, workspaceID: "w1")
        queue.enqueue(prompt)
        await queue.reconcile(with: HostSnapshot(version: "0.9.5", agents: [
            Agent(paneID: Self.paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: Self.session))
        ]))
        let entry = try #require(queue.entries.first)
        #expect(entry.problem == .mayHaveBeenSent)

        await connection.expect(.snapshot, wire: Self.snapshot())
        await model.poll()
        model.putBack(entry.id)
        #expect(model.draft == "可能已送出")
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.send()

        let keys = await connection.promptKeys
        #expect(keys == [prompt.idempotencyKey])
    }

    @Test(
        "主機回覆過(含無法證明)的「可能已送出」放回輸入框、原文再送:換新的識別碼,不會只拿回舊結果",
        arguments: [SafeSend.Result.unconfirmed(.unproven), .unconfirmed(.hostRestarted), .unconfirmed(.mayBeInTerminal), .noResponse])
    func putBackAfterHostReplyUsesNewKey(_ outcome: SafeSend.Result) async throws {
        let (connection, model, prompts) = try await Self.modelWithMaybeSentPutBack(texts: ["可能已送出"], step: nil, outcome: outcome)

        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.send()

        let keys = await connection.promptKeys
        #expect(keys.count == 1)
        #expect(try keys.first != .some(prompts.element(at: 0).idempotencyKey))
    }

    @Test("放回後改過文字再送:換新的識別碼(內容不同,不能沿用)")
    func putBackThenEditedUsesNewKey() async throws {
        let deliveries = OfflineQueueTests.Deliveries()
        deliveries.outcome = .unconfirmed(.connectionLost)
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { Self.start }, deliver: deliveries.deliver)
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: Self.paneID,
            knownSessionID: Self.session, cache: InMemoryConversationCache(), clock: ConversationClock(now: { Self.start }),
            sendStages: SendStages(offlineQueue: OfflineQueueStep(queue: queue)))
        let prompt = OutgoingPrompt(text: "原文", paneID: Self.paneID, expectedSession: Self.session, createdAt: Self.start, workspaceID: "w1")
        queue.enqueue(prompt)
        await queue.reconcile(with: HostSnapshot(version: "0.9.5", agents: [
            Agent(paneID: Self.paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: Self.session))
        ]))
        await connection.expect(.snapshot, wire: Self.snapshot())
        await model.poll()
        model.putBack(try #require(queue.entries.first).id)
        model.draft = "改過的原文"
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.send()

        let keys = await connection.promptKeys
        #expect(keys.count == 1)
        #expect(keys.first != .some(prompt.idempotencyKey))
    }

    /// 離線佇列裡一則「可能已送出」的訊息,放回輸入框後的聊天(管線多一個自訂步驟)。
    static func modelWithMaybeSentPutBack(
        texts: [String], step: (any SendStep)?, outcome: SafeSend.Result = .unconfirmed(.connectionLost)
    ) async throws -> (FakeHostConnection, ConversationModel, [OutgoingPrompt]) {
        let deliveries = OfflineQueueTests.Deliveries()
        deliveries.outcome = outcome
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { start }, deliver: deliveries.deliver)
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: paneID,
            knownSessionID: session, cache: InMemoryConversationCache(), clock: ConversationClock(now: { start }),
            sendStages: SendStages(offlineQueue: OfflineQueueStep(queue: queue), custom: step.map { [$0] } ?? []))
        let prompts = texts.map { OutgoingPrompt(text: $0, paneID: paneID, expectedSession: session, createdAt: start, workspaceID: "w1") }
        prompts.forEach { queue.enqueue($0) }
        await queue.reconcile(with: HostSnapshot(version: "0.9.5", agents: [
            Agent(paneID: paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: session))
        ]))
        await connection.expect(.snapshot, wire: snapshot())
        await model.poll()
        for entry in queue.entries { model.putBack(entry.id) }
        return (connection, model, prompts)
    }

    @Test("放回後第一次送出被管線擋下(機密偵測)而放回草稿:再送仍沿用原識別碼,Agent 只收到一次")
    func putBackKeySurvivesPipelineHalt() async throws {
        var halts = 1
        let haltOnce = SendStepClosure { prompt, _ in
            if halts > 0 {
                halts -= 1
                return .halt(SendHalt(restoresDraft: true))
            }
            return .proceed(prompt)
        }
        let (connection, model, prompts) = try await Self.modelWithMaybeSentPutBack(texts: ["可能已送出"], step: haltOnce)

        await model.send()  // 被擋下,草稿放回
        #expect(model.draft == "可能已送出")
        #expect(await connection.promptKeys.isEmpty)

        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        await model.send()

        #expect(try await connection.promptKeys == [prompts.element(at: 0).idempotencyKey])
    }

    @Test("連續放回兩則「可能已送出」:各自保留自己的識別碼")
    func twoPutBacksKeepTheirOwnKeys() async throws {
        let (connection, model, prompts) = try await Self.modelWithMaybeSentPutBack(texts: ["第一則", "第二則"], step: nil)
        #expect(model.draft.contains("第一則") && model.draft.contains("第二則"))

        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        model.draft = "第一則"
        await model.send()
        await connection.expect(.snapshot, wire: Self.snapshot())
        await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
        model.draft = "第二則"
        await model.send()

        #expect(try await connection.promptKeys == [prompts.element(at: 0).idempotencyKey, prompts.element(at: 1).idempotencyKey])
    }

    @Test("放回 T、改送 T'、之後再送 T:T 用新識別碼(舊識別碼只在放回到下一次送出之間有效)")
    func staleCarriedKeyIsNotReusedLater() async throws {
        let (connection, model, prompts) = try await Self.modelWithMaybeSentPutBack(texts: ["好"], step: nil)
        for text in ["好,但請先跑測試", "好"] {
            await connection.expect(.snapshot, wire: Self.snapshot())
            await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
            model.draft = text
            await model.send()
        }

        let keys = await connection.promptKeys
        try #require(keys.count == 2)
        #expect(try keys.element(at: 0) != prompts.element(at: 0).idempotencyKey)
        #expect(try keys.element(at: 1) != prompts.element(at: 0).idempotencyKey)
    }

    @Test("同文字兩筆都放回:先放回的先用、各用一次,第三次送同樣的字換新識別碼")
    func sameTextPutBacksAreUsedInOrder() async throws {
        let (connection, model, prompts) = try await Self.modelWithMaybeSentPutBack(texts: ["繼續", "繼續"], step: nil)
        for _ in 0..<3 {
            await connection.expect(.snapshot, wire: Self.snapshot())
            await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
            model.draft = "繼續"
            await model.send()
        }

        let keys = await connection.promptKeys
        try #require(keys.count == 3)
        #expect(try keys.element(at: 0) == prompts.element(at: 0).idempotencyKey)
        #expect(try keys.element(at: 1) == prompts.element(at: 1).idempotencyKey)
        #expect(try !prompts.map(\.idempotencyKey).contains(keys.element(at: 2) ?? ""))
    }

    @Test("放回的筆數有上限:超過時丟最舊的,最舊那則再送換新識別碼")
    func carriedKeysAreBounded() async throws {
        let texts = (1...(ConversationModel.carriedSendLimit + 2)).map { "第\($0)則" }
        let (connection, model, prompts) = try await Self.modelWithMaybeSentPutBack(texts: texts, step: nil)

        // 先送最新的一則(仍沿用),再送最舊的(已被丟掉,換新識別碼;不符的送出會清掉整批,所以順序不能反)。
        for index in [texts.count - 1, 0] {
            await connection.expect(.snapshot, wire: Self.snapshot())
            await connection.stub(.agentPrompt, PromptReply(writtenOnly: false))
            model.draft = texts[index]
            await model.send()
        }
        let keys = await connection.promptKeys
        try #require(keys.count == 2)
        #expect(try keys.element(at: 0) == prompts[texts.count - 1].idempotencyKey)
        #expect(try keys.element(at: 1) != prompts.element(at: 0).idempotencyKey)
    }

    @Test("舊版存的離線佇列(沒有識別碼)讀得回來;補送時補一個識別碼")
    func legacyQueueWithoutKeyLoads() async throws {
        let blobs = ProtectedOfflineQueueStoreTests.MemoryBlobs()
        let legacyEntry = #"[{"id":"7D3A9C1E-1111-4222-8333-944455556666","text":"舊的","paneID":"w1:p6","workspaceID":"w1","sessionID":"s-1","createdAt":"# +
            "\(Self.start.timeIntervalSinceReferenceDate)}]"
        blobs.seed(Data(legacyEntry.utf8), account: "demo")
        let store = ProtectedOfflineQueueStore(blobs: blobs, legacy: ProtectedOfflineQueueStoreTests.emptyLegacy())
        var keys: [String?] = []
        let queue = OfflineQueue(host: "demo", store: store, now: { Self.start }) { _, destination in
            keys.append(destination.idempotencyKey)
            return .delivered
        }
        let entry = try #require(queue.entries.first)
        #expect(entry.text == "舊的")
        #expect(entry.idempotencyKey == nil)

        await queue.reconcile(with: HostSnapshot(version: "0.9.5", agents: [
            Agent(paneID: Self.paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: "s-1"))
        ]))

        #expect(keys.count == 1)
        #expect(keys.first??.isEmpty == false)
    }

    // MARK: - 依序送出

    @Test("同一個對話依序送出:前一則送完,後一則才開始;不同對話不互等")
    func laneSerializesPerPane() async throws {
        let lane = SendLane()
        var log: [String] = []
        let gate = AsyncStream<Void>.makeStream()

        let first = Task { @MainActor in
            await lane.run(pane: "p1", attempt: SendAttempt(source: .submit, idempotencyKey: nil, text: "")) {
                log.append("first start")
                for await _ in gate.stream { break }
                log.append("first end")
            }
        }
        #expect(try await Self.eventually { log == ["first start"] })
        let second = Task { @MainActor in
            await lane.run(pane: "p1", attempt: SendAttempt(source: .submit, idempotencyKey: nil, text: "")) { log.append("second") }
        }
        let other = Task { @MainActor in
            await lane.run(pane: "p2", attempt: SendAttempt(source: .submit, idempotencyKey: nil, text: "")) { log.append("other pane") }
        }
        await other.value
        #expect(log == ["first start", "other pane"])

        gate.continuation.yield()
        await first.value
        await second.value
        #expect(log == ["first start", "other pane", "first end", "second"])
    }

    @Test("離線佇列補送與聊天送出共用同一條依序送出的線")
    func offlineQueueUsesLane() async throws {
        let lane = SendLane()
        var log: [String] = []
        let gate = AsyncStream<Void>.makeStream()
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { Self.start }, lane: lane) { text, _ in
            log.append(text)
            return .delivered
        }
        queue.enqueue(OutgoingPrompt(text: "補送", paneID: Self.paneID, expectedSession: "s-1", createdAt: Self.start, workspaceID: "w1"))
        let holding = Task { @MainActor in
            await lane.run(pane: Self.paneID, attempt: SendAttempt(source: .submit, idempotencyKey: nil, text: "")) {
                log.append("聊天送出中")
                for await _ in gate.stream { break }
            }
        }
        #expect(try await Self.eventually { log == ["聊天送出中"] })
        // immediate:同步跑到第一個暫停點(排在這個 pane 的後面等),回來時已在等。
        let replay = Task.immediate { @MainActor in
            await queue.reconcile(with: HostSnapshot(version: "0.9.5", agents: [
                Agent(paneID: Self.paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: "s-1"))
            ]))
        }
        #expect(log == ["聊天送出中"])

        gate.continuation.yield()
        await holding.value
        await replay.value
        #expect(log == ["聊天送出中", "補送"])
    }
}
