import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 核准等待中,輸入列送出的文字當拒絕理由(#976,#900 剩餘項)。
/// 守分支:有無核准、有無 `deny_reason` 旗標、唯讀、離線、取消改回一般送出;
/// 並確認走拒絕理由時不經送出管線(離線佇列、做完再送),一般送出的路徑不變。
@MainActor
@Suite("核准等待中的輸入列送出")
struct ConversationDenyReasonSendTests {
    /// 腳本化的主機服務:能力、唯讀由測試決定,記下送出的核准回答。
    final class Host: AgentRequestHosting {
        let features: [String]
        let readOnly: Bool
        let delivered: Bool?
        let answerError = Mutex<(any Error)?>(nil)
        let answers = Mutex<[PermissionChoice]>([])
        /// 送出回答前執行(測試用來模擬「送出期間使用者又打了字」)。
        let beforeAnswer = Mutex<(@Sendable () async -> Void)?>(nil)
        private let continuation = Mutex<AsyncThrowingStream<AgentRequestUpdate, any Error>.Continuation?>(nil)
        let subscribed = Mutex(false)

        init(features: [String] = ["agent_requests", "deny_reason"], readOnly: Bool = false, delivered: Bool? = nil) {
            self.features = features
            self.readOnly = readOnly
            self.delivered = delivered
        }

        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { feature.isAdvertised(in: features) }
        func isReadOnlyDevice() async throws -> Bool { readOnly }
        func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
            let (stream, continuation) = AsyncThrowingStream<AgentRequestUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscribed.withLock { $0 = true }
            return stream
        }
        func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt {
            answers.withLock { $0.append(choice) }
            if let hook = beforeAnswer.withLock({ $0 }) { await hook() }
            if let error = answerError.withLock({ $0 }) { throw error }
            return PermissionAnswerReceipt(reasonDelivered: delivered)
        }
        func pendingAgentRequests() async throws -> [HostServiceProtocol.AgentRequest] { throw HostServiceError.unreachable }
        func answerQuestion(
            agentRequestID: String, action: HostServiceProtocol.QuestionAction,
            answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
        ) async throws -> HostServiceProtocol.QuestionAnswerResult {
            throw HostServiceError.unexpectedResponse
        }
        func push(_ update: AgentRequestUpdate) { continuation.withLock { $0 }?.yield(update) }
        func end(throwing error: (any Error)? = HostServiceError.connectionLost) { continuation.withLock { $0 }?.finish(throwing: error) }
    }

    static let denyFeatures = ["agent_requests", "deny_reason"]

    static func permission(_ id: String = "a", pane: String = ConversationModelTests.paneID) -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: id, kind: .permission, paneId: pane, sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: "{}", options: []))
    }

    struct Fixture {
        let setup: ConversationSendTests.Setup
        let host: Host
        let requests: AgentRequestsModel
        let observing: Task<Void, Never>
    }

    /// 聊天開好、核准請求訂閱完成(`pending` 為空就沒有核准卡)。
    static func fixture(
        host: Host = Host(), pending: [HostServiceProtocol.AgentRequest]? = nil,
        make: ConversationSendTests.MakeModel? = nil, answerHoldSleep: Sleep? = nil
    ) async throws -> Fixture {
        let setup = try await ConversationSendTests.opened(make: make)
        let requests = AgentRequestsModel(host: host, answerHoldSleep: answerHoldSleep)
        setup.model.agentRequests = requests
        let observing = Task { await requests.observe() }
        try await pollWhile(interval: .milliseconds(10)) { !host.subscribed.withLock({ $0 }) }
        host.push(.snapshot(pending ?? [permission()]))
        try await pollWhile(interval: .milliseconds(10)) { !requests.isLive }
        return Fixture(setup: setup, host: host, requests: requests, observing: observing)
    }

    static func expectPlainSend(_ setup: ConversationSendTests.Setup) async {
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot())
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.delivered)
    }

    // MARK: - 走拒絕理由

    @Test("核准等待中、主機有 deny_reason:輸入列的文字(去頭尾空白)當拒絕理由送出,不送給 Agent 當 prompt")
    func draftBecomesDenyReason() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        #expect(f.setup.model.sendsAsDenyReason)
        f.setup.model.draft = "  改用 rg  "

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 } == [.denyWithReason("改用 rg")])
        #expect(f.setup.model.draft.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).isEmpty)
        #expect(f.requests.board.cards.first?.resolution == .answered)
        #expect(f.setup.model.notice == nil)
    }

    @Test("核准卡剛換上來:按送出什麼都不送(也不當一般訊息),文字留著、不另外提示(#1705)")
    func justArrivedCardKeepsDraft() async throws {
        let f = try await Self.fixture(answerHoldSleep: { _ in try await suspendUntilCancelled() })
        defer { f.observing.cancel() }
        f.setup.model.draft = "改用 rg"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).isEmpty)
        #expect(f.setup.model.draft == "改用 rg")
        #expect(f.setup.model.notice == nil)
    }

    @Test("理由含機密:擋下、什麼都不送、草稿留著、說明原因;沒有「仍要送出」")
    func secretReasonIsBlockedWithoutOverride() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        f.setup.model.draft = "用 password=hunter2hunter2 登入"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).isEmpty)
        #expect(f.setup.model.draft == "用 password=hunter2hunter2 登入")
        #expect(f.setup.model.notice == .denyReasonHasSecret)
        #expect(f.requests.board.cards.first?.isAwaiting == true)
    }

    @Test("主機回 message_delivered:false:卡片標成「已拒絕,但說明沒送到」,草稿清掉")
    func reasonNotDeliveredMarksCard() async throws {
        let f = try await Self.fixture(host: Host(delivered: false))
        defer { f.observing.cancel() }
        f.setup.model.draft = "改用 rg"

        await f.setup.model.send()

        #expect(f.requests.board.cards.first?.resolution == .deniedReasonNotDelivered)
    }

    @Test("理由沒送達(message_delivered:false):理由原文放回輸入框並說明,核准已結束所以改走一般送出(#1063)")
    func reasonNotDeliveredPutsReasonBack() async throws {
        let f = try await Self.fixture(host: Host(delivered: false))
        defer { f.observing.cancel() }
        f.setup.model.draft = "改用 rg"

        await f.setup.model.send()

        #expect(f.setup.model.draft == "改用 rg")
        #expect(f.setup.model.notice == .denyReasonNotDelivered)
        #expect(!f.setup.model.sendsAsDenyReason)
    }

    @Test("送出期間使用者新打的字保留,只清掉送出的那段(#1063)")
    func typingDuringSendIsKept() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        let model = f.setup.model
        f.host.beforeAnswer.withLock {
            $0 = { @Sendable in await MainActor.run { model.draft = "新打的" } }
        }
        model.draft = "改用 rg"

        await model.send()

        #expect(f.host.answers.withLock { $0 } == [.denyWithReason("改用 rg")])
        #expect(model.draft == "新打的")
    }

    @Test("理由超過 2,000 字:端上直接說明、不送主機,草稿留著(#1063)")
    func overlongReasonIsNotSent() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        let long = String(repeating: "長", count: 2_001)
        f.setup.model.draft = long

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(f.setup.model.notice == .denyReasonTooLong)
        #expect(f.setup.model.draft == long)
        #expect(f.requests.board.cards.first?.isAwaiting == true)
    }

    @Test("理由送出後結果不明:理由放回輸入框,說無法確認而不是送出失敗")
    func unknownOutcomeSaysUnconfirmed() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        f.host.answerError.withLock { $0 = HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost) }
        f.setup.model.draft = "改用 rg"

        await f.setup.model.send()

        #expect(f.setup.model.notice == .denyReasonUnconfirmed)
        #expect(f.setup.model.draft == "改用 rg")
        #expect(f.host.answers.withLock { $0.count } == 1)
    }

    /// 理由結果不明,之後主機清單沒有那張卡了。
    static func unknownThenGone() async throws -> Fixture {
        let f = try await fixture()
        f.host.answerError.withLock { $0 = HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost) }
        f.setup.model.draft = "改用 rg"
        await f.setup.model.send()
        f.host.push(.snapshot([]))
        try await pollWhile(interval: .milliseconds(10)) { f.requests.board.cards.first?.resolution != .answerMissed }
        return f
    }

    @Test("結果不明的理由:卡片收掉後不會被當成一般訊息直接送出,要明確改成一般訊息")
    func unconfirmedReasonIsHeldAfterCardGoes() async throws {
        let f = try await Self.unknownThenGone()
        defer { f.observing.cancel() }
        let model = f.setup.model

        await model.send()

        #expect(model.holdsUnconfirmedDenyReason)
        #expect(model.draft == "改用 rg")
        #expect(model.notice == .denyReasonUnconfirmed)
        #expect(await ConversationSendTests.promptRequests(f.setup).isEmpty)

        model.cancelDenyReason()
        #expect(!model.holdsUnconfirmedDenyReason)
        await Self.expectPlainSend(f.setup)
        await model.send()
        #expect(await ConversationSendTests.promptRequests(f.setup).count == 1)
    }

    /// 離開聊天再回來:同一份草稿庫建一個新的聊天 model,打開讀完。
    static func reentered(_ f: Fixture) async -> ConversationModel {
        let model = ConversationModel(
            client: HerdrClient(channel: f.setup.host, sleep: RecordingSleeper().sleep),
            transcripts: TranscriptReader(connection: ShellConversationConnection(host: f.setup.host)),
            paneID: ConversationModelTests.paneID, knownSessionID: ConversationModelTests.sessionID,
            cache: InMemoryConversationCache(), clock: TestClock().clock, drafts: f.setup.drafts, sleep: RecordingSleeper().sleep)
        model.agentRequests = f.requests
        await f.setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot())
        await model.poll()
        return model
    }

    @Test("扣住的理由跟著草稿:離開聊天再回來仍扣住;改成一般訊息後再回來就不扣")
    func holdSurvivesReentering() async throws {
        let f = try await Self.unknownThenGone()
        defer { f.observing.cancel() }

        let again = await Self.reentered(f)
        #expect(again.draft == "改用 rg")
        #expect(again.holdsUnconfirmedDenyReason)
        await again.send()
        #expect(again.notice == .denyReasonUnconfirmed)
        #expect(await ConversationSendTests.promptRequests(f.setup).isEmpty)

        again.cancelDenyReason()
        #expect(!(await Self.reentered(f)).holdsUnconfirmedDenyReason)
    }

    @Test("清空輸入框就不再扣住:之後打的字照一般送出")
    func clearingDraftReleasesHold() async throws {
        let f = try await Self.unknownThenGone()
        defer { f.observing.cancel() }

        f.setup.model.draft = ""
        f.setup.model.draft = "看一下 README"

        #expect(!f.setup.model.holdsUnconfirmedDenyReason)
    }

    @Test("取消「當作拒絕理由」:這張卡改回一般送出;下一張核准卡再回到拒絕理由")
    func cancelSendsPlainThenNextCardIsDenyAgain() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        f.setup.model.cancelDenyReason()
        #expect(!f.setup.model.sendsAsDenyReason)
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "先別管這個,看一下 README"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).count == 1)

        f.host.push(.opened(Self.permission("b")))
        try await pollWhile(interval: .milliseconds(10)) { f.requests.board.card(forPane: ConversationModelTests.paneID)?.id != "b" }
        #expect(f.setup.model.sendsAsDenyReason)
    }

    // MARK: - 送不出去時依原因說明

    private static func sendFailing(with error: any Error) async throws -> (model: ConversationModel, host: Host, requests: AgentRequestsModel) {
        let f = try await fixture()
        f.host.answerError.withLock { $0 = error }
        f.setup.model.draft = "改用 rg"
        await f.setup.model.send()
        f.observing.cancel()
        return (f.setup.model, f.host, f.requests)
    }

    @Test("送出時主機說這支裝置唯讀:說明唯讀(重試沒用),文字留著,卡片還在等")
    func readOnlyFailureExplainsReadOnly() async throws {
        let r = try await Self.sendFailing(with: HostServiceError.readOnlyDevice)
        #expect(r.model.notice == .readOnlyDevice)
        #expect(r.model.draft == "改用 rg")
        #expect(r.requests.board.cards.first?.isAwaiting == true)
        #expect(!r.model.sendsAsDenyReason, "唯讀後不該再走拒絕理由")
    }

    @Test("送出時連線中斷:說明連不上主機,不是「再試一次」")
    func connectionFailureExplainsOffline() async throws {
        let r = try await Self.sendFailing(with: HostServiceError.connectionLost)
        #expect(r.model.notice == .offline)
        #expect(r.model.draft == "改用 rg")
    }

    @Test("其他送出失敗:提示再試一次,文字留著")
    func otherFailureAsksToRetry() async throws {
        let r = try await Self.sendFailing(with: HostServiceError.unexpectedResponse)
        #expect(r.model.notice == .denyReasonNotSent)
        #expect(r.model.draft == "改用 rg")
    }

    @Test("送出時核准已結束(別處先答、逾時):說明已結束,文字留著、可改成一般訊息送")
    func endedExplainsAndKeepsDraft() async throws {
        let r = try await Self.sendFailing(with: AgentRequestError.gone)
        #expect(r.model.notice == .denyReasonEnded)
        #expect(r.model.draft == "改用 rg")
        #expect(!r.model.sendsAsDenyReason, "卡片已結束,輸入列回到一般送出")
    }

    @Test("只能到終端機回答:說明到終端機,文字留著")
    func terminalOnlyExplains() async throws {
        let r = try await Self.sendFailing(with: AgentRequestError.terminalOnly)
        #expect(r.model.notice == .denyReasonTerminalOnly)
        #expect(r.model.draft == "改用 rg")
    }

    @Test("理由過長(主機拒收):說明字數上限,文字留著,卡片還在等、輸入列仍走拒絕理由(#1048)")
    func overlongReasonExplainsLimit() async throws {
        let r = try await Self.sendFailing(with: AgentRequestError.reasonRejected)
        #expect(r.model.notice == .denyReasonTooLong)
        #expect(r.model.draft == "改用 rg")
        #expect(r.requests.board.cards.first?.isAwaiting == true)
        #expect(r.model.sendsAsDenyReason)
    }

    // MARK: - 指令不當理由

    @Test("以 / 或 ! 開頭的文字是指令:不分流、輸入列說明消失;改成一般文字又回來")
    func commandsAreNotReasons() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        for command in ["/model", "  /effort", "!ls", "!git status"] {
            f.setup.model.draft = command
            #expect(!f.setup.model.sendsAsDenyReason, "\(command) 不該當拒絕理由")
        }
        f.setup.model.draft = "不要用 /tmp,改用專案資料夾"
        #expect(f.setup.model.sendsAsDenyReason)
        f.setup.model.draft = ""
        #expect(f.setup.model.sendsAsDenyReason)
    }

    @Test("核准等待時送出 !ls:照 shell 指令原路徑送出,不當拒絕理由")
    func shellCommandKeepsOriginalPath() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "!ls"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(f.requests.board.cards.first?.isAwaiting == true)
        #expect(f.setup.model.draft.isEmpty)
    }

    // MARK: - 維持現狀的分支

    @Test("沒有等待中的核准:輸入列行為完全不變(照一般 prompt 送出)")
    func noApprovalSendsPlain() async throws {
        let f = try await Self.fixture(pending: [])
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "整理 CSV"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).count == 1)
    }

    @Test("主機沒宣告 deny_reason:維持現狀,輸入列不改走拒絕理由")
    func noFlagSendsPlain() async throws {
        let f = try await Self.fixture(host: Host(features: ["agent_requests"]))
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "整理 CSV"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).count == 1)
    }

    @Test("唯讀裝置:不走拒絕理由")
    func readOnlyDoesNotRoute() async throws {
        let f = try await Self.fixture(host: Host(readOnly: true))
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
    }

    @Test("核准請求的連線離線(訂閱中斷):不走拒絕理由")
    func requestsOfflineDoesNotRoute() async throws {
        let f = try await Self.fixture()
        #expect(f.setup.model.sendsAsDenyReason)
        f.host.end()
        await f.observing.value
        #expect(!f.requests.isOnline)
        #expect(!f.setup.model.sendsAsDenyReason)
    }

    @Test("聊天自己判定離線(讀不到快照):不走拒絕理由,離線佇列照舊接手")
    func chatOfflineDoesNotRoute() async throws {
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { Date() }) { _, _ in .delivered }
        let f = try await Self.fixture { client, transcripts, drafts in
            ConversationModel(
                client: client, transcripts: transcripts, paneID: ConversationModelTests.paneID,
                knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(),
                clock: TestClock().clock, drafts: drafts, sendStages: SendStages(offlineQueue: OfflineQueueStep(queue: queue)),
                sleep: RecordingSleeper().sleep)
        }
        defer { f.observing.cancel() }
        #expect(f.setup.model.sendsAsDenyReason)
        await OfflineQueueTests.goOffline(f.setup)
        #expect(f.setup.model.isOffline)
        #expect(!f.setup.model.sendsAsDenyReason)
        f.setup.model.draft = "連上再送"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(queue.entries.map(\.text) == ["連上再送"])
    }

    @Test("有附件時不走拒絕理由(理由只有文字),送出照一般訊息")
    func attachmentsDoNotRoute() async throws {
        let dependencies = ComposerAttachments.Dependencies(
            uploader: FakeHostUploader(),
            store: FileAttachmentStore(directory: FileManager.default.temporaryDirectory.appending(path: "purrdr-deny-\(UUID().uuidString)")),
            makeName: { UploadFileName("img-1.jpg")! }, makeFileName: { _ in HostUploadName("a-b-c.txt")! }, videoCompressor: nil,
            isOnCellular: { false })
        let f = try await Self.fixture { client, transcripts, drafts in
            // 草稿裡留著一個附件:model 建立時還原到輸入列。
            drafts.saveAttachments(
                [ComposerAttachment(kind: .file, fileName: HostUploadName("notes.txt")!, displayName: "notes.txt", byteCount: 5)],
                chatKey: ConversationModelTests.paneID)
            return ConversationModel(
                client: client, transcripts: transcripts, paneID: ConversationModelTests.paneID,
                knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(),
                clock: TestClock().clock, drafts: drafts, images: dependencies, sleep: RecordingSleeper().sleep)
        }
        defer { f.observing.cancel() }
        #expect(!f.setup.model.attachments.isEmpty)
        #expect(!f.setup.model.sendsAsDenyReason)
    }

    @Test("別的 Pane 的核准卡不影響這個聊天")
    func otherPaneCardDoesNotRoute() async throws {
        let f = try await Self.fixture(pending: [Self.permission(pane: "w9:p9")])
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
    }

    // MARK: - 送出管線不受影響

    @Test("走拒絕理由不經送出管線(做完再送不排隊);取消後的一般送出照常經過管線")
    func pipelineUntouched() async throws {
        let calls = Mutex(0)
        let step = SendStepClosure { prompt, _ in
            calls.withLock { $0 += 1 }
            return .proceed(prompt)
        }
        let f = try await Self.fixture { client, transcripts, drafts in
            ConversationModel(
                client: client, transcripts: transcripts, paneID: ConversationModelTests.paneID,
                knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(),
                clock: TestClock().clock, drafts: drafts, sendStages: SendStages(custom: [step]), sleep: RecordingSleeper().sleep)
        }
        defer { f.observing.cancel() }
        f.setup.model.draft = "改用 rg"

        await f.setup.model.send()
        #expect(calls.withLock { $0 } == 0)
        #expect(f.host.answers.withLock { $0 }.count == 1)

        // 一般送出(沒有核准卡的另一個聊天狀態:取消改回)仍經過管線。
        f.host.push(.opened(Self.permission("b")))
        try await pollWhile(interval: .milliseconds(10)) { f.requests.board.card(forPane: ConversationModelTests.paneID)?.id != "b" }
        f.setup.model.cancelDenyReason()
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "一般訊息"
        await f.setup.model.send()
        #expect(calls.withLock { $0 } == 1)
    }
}
