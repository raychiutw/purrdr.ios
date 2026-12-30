import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 清除授權、回答核准與提問、新裝置核准這類會改變主機的請求:失敗時要分得出「沒寫出」和「已寫出、結果不明」。三種傳輸共用 `HostServiceSession`。
@Suite("請求有沒有寫出到主機")
struct HostRequestOutcomeTests {
    private static let welcomeTimeout = Duration.seconds(901)
    private static let dialDeadline = Duration.seconds(902)

    private static func connection(_ host: RevokeHost, deadlineFiresOnRevoke: Bool = false) -> HTTPSHostConnection {
        HTTPSHostConnection(
            transport: WebSocketHostServiceTransport(address: HostServiceAddress("http://127.0.0.1:1")!, connecting: host),
            deviceToken: { "token" },
            sleep: { duration in
                // 寫出失敗後等讀取端的寬限:立刻到。
                if duration == HostServiceSession.sendFailureGrace { return }
                // 請求期限:等主機收到 revoke 才到,順序固定。
                if deadlineFiresOnRevoke, duration == HostCommandDeadline.standard { return await host.revokeReceived.wait() }
                try await suspendUntilCancelled()
            },
            welcomeTimeout: welcomeTimeout, dialDeadline: dialDeadline)
    }

    private static func revokeError(_ host: RevokeHost, deadlineFiresOnRevoke: Bool = false) async -> (any Error)? {
        let connection = connection(host, deadlineFiresOnRevoke: deadlineFiresOnRevoke)
        do {
            try await connection.revokePairedDevice("a07c55e19d3b6f21")
            return nil
        } catch {
            return error
        }
    }

    @Test("寫出後斷線:結果不明,帶著原因")
    func disconnectAfterWriting() async {
        let error = await Self.revokeError(RevokeHost(.disconnects))
        #expect((error as? HostRequestOutcomeUnknown)?.cause as? HostServiceError == .connectionLost)
    }

    @Test("寫出時傳輸層回斷網或連不上:位元組可能已經出去,結果不明", arguments: [HostServiceError.notOnTailnet, .unreachable])
    func writeFailure(failure: HostServiceError) async {
        let error = await Self.revokeError(RevokeHost(.sendFails(failure)))
        #expect((error as? HostRequestOutcomeUnknown)?.cause as? HostServiceError == failure)
    }

    @Test("寫出後等回覆逾時:結果不明")
    func timeoutAfterWriting() async {
        let error = await Self.revokeError(RevokeHost(.silent), deadlineFiresOnRevoke: true)
        #expect((error as? HostRequestOutcomeUnknown)?.cause as? HerdrError == .deadlineExceeded)
    }

    @Test("撥號就失敗:沒寫出,原錯誤照丟", arguments: [HostServiceError.connectionLost, .unreachable])
    func dialFailure(failure: HostServiceError) async {
        let error = await Self.revokeError(RevokeHost(.dialFails(failure)))
        #expect(error as? HostServiceError == failure)
    }

    @Test("主機回覆的錯誤照原樣丟")
    func hostReply() async {
        let error = await Self.revokeError(RevokeHost(.replies(#""type":"error","code":"device_unknown","message":"unknown""#)))
        #expect(error as? HostServiceError == .deviceUnknown)
    }

    @Test("主機以權杖被拒關閉連線:明確沒做,不說結果不明")
    func tokenRejected() async {
        let error = await Self.revokeError(RevokeHost(.rejectsToken))
        #expect(error as? HostServiceError == .deviceTokenRevoked)
    }

    /// 回答核准、提問與新裝置核准走同一條判斷(#1648)。
    enum Answer: CaseIterable, Sendable {
        case permission, question, device
    }

    private static func answerError(_ answer: Answer, _ host: RevokeHost, deadlineFiresOnWrite: Bool = false) async -> (any Error)? {
        let connection = connection(host, deadlineFiresOnRevoke: deadlineFiresOnWrite)
        do {
            switch answer {
            case .permission: _ = try await connection.answerPermission(agentRequestID: "a", choice: .denyWithReason("改用 rg"))
            case .question: _ = try await connection.answerQuestion(agentRequestID: "a", action: .cancel, answers: [], note: nil)
            case .device: _ = try await connection.answerDeviceApproval(id: "a", approve: true, verificationCode: "482913")
            }
            return nil
        } catch {
            return error
        }
    }

    @Test("回答寫出後斷線:結果不明", arguments: Answer.allCases)
    func answerDisconnectAfterWriting(answer: Answer) async {
        let error = await Self.answerError(answer, RevokeHost(.disconnects))
        #expect((error as? HostRequestOutcomeUnknown)?.cause as? HostServiceError == .connectionLost)
    }

    @Test("回答寫出後等回覆逾時:結果不明", arguments: Answer.allCases)
    func answerTimeoutAfterWriting(answer: Answer) async {
        let error = await Self.answerError(answer, RevokeHost(.silent), deadlineFiresOnWrite: true)
        #expect((error as? HostRequestOutcomeUnknown)?.cause as? HerdrError == .deadlineExceeded)
    }

    @Test("回答還沒寫出就失敗:原錯誤照丟", arguments: Answer.allCases)
    func answerDialFailure(answer: Answer) async {
        let error = await Self.answerError(answer, RevokeHost(.dialFails(.unreachable)))
        #expect(error as? HostServiceError == .unreachable)
    }

    @Test(
        "主機明確回覆的錯誤照舊判讀",
        arguments: [
            (Answer.permission, "agent_request_unknown", AgentRequestError.gone),
            (.permission, "agent_request_terminal_only", .terminalOnly),
            (.question, "agent_request_unknown", .gone),
            (.question, "agent_request_terminal_only", .terminalOnly),
        ])
    func answerHostReply(answer: Answer, code: String, expected: AgentRequestError) async {
        let error = await Self.answerError(answer, RevokeHost(.replies(#""type":"error","code":"\#(code)","message":"no""#)))
        #expect(error as? AgentRequestError == expected)
    }

    @Test("invalid_message 只有理由真的超長才是理由問題(主機對「已經在回答」也回這個碼)")
    func invalidMessageIsNotAlwaysTooLong() async {
        let error = await Self.answerError(.permission, RevokeHost(.replies(#""type":"error","code":"invalid_message","message":"no""#)))
        #expect(error != nil)
        #expect(!(error is AgentRequestError))
    }

    @Test(
        "新裝置核准的主機回覆照舊判讀",
        arguments: [("device_approval_closed", DeviceApprovalError.closed), ("device_approval_code_mismatch", .codeMismatch)])
    func deviceHostReply(code: String, expected: DeviceApprovalError) async {
        let error = await Self.answerError(.device, RevokeHost(.replies(#""type":"error","code":"\#(code)","message":"no""#)))
        #expect(error as? DeviceApprovalError == expected)
    }

    @Test(
        "主機回覆畫面已變、唯讀:照舊",
        arguments: Answer.allCases, [("pane_changed", HostServiceError.paneChanged), ("read_only_device", .readOnlyDevice)])
    func answerHostServiceReply(answer: Answer, reply: (code: String, expected: HostServiceError)) async {
        let error = await Self.answerError(answer, RevokeHost(.replies(#""type":"error","code":"\#(reply.code)","message":"no""#)))
        #expect(error as? HostServiceError == reply.expected)
    }

    @Test("還排在佇列裡就放棄的請求,之後不會再寫出")
    func withdrawnRequestIsNeverWritten() async throws {
        let host = RevokeHost(.silent, holding: "devices.list")
        let session = HostServiceSession(
            socket: host, deviceToken: "token", heartbeat: .standard, sleep: { _ in try await suspendUntilCancelled() })
        await session.start()
        await session.enableRequestDiagnostics()
        let first = Task { try await session.request { .devicesList(.init(requestId: $0)) } }
        try await waitUntil { host.sent.contains("devices.list") }

        let mark = RequestWriteMark()
        let revoke = Task { try await session.request({ .devicesRevoke(.init(requestId: $0, deviceId: "a")) }, mark: mark) }
        try await waitUntil { await session.timeoutSnapshot().pending == 2 }
        #expect(mark.withdraw())
        await host.release.open()
        let last = Task { try await session.request { .devicesList(.init(requestId: $0)) } }
        try await waitUntil { host.sent.filter { $0 == "devices.list" }.count == 2 }

        #expect(!host.sent.contains("devices.revoke"))
        for task in [first, revoke, last] { task.cancel() }
        await session.close()
    }
}

/// 握手照常回覆,會改變主機的請求依腳本失敗。
private final class RevokeHost: WebSocketConnecting, WebSocketSession {
    enum Script: Sendable {
        case dialFails(HostServiceError)
        case sendFails(HostServiceError)
        case disconnects
        case silent
        case rejectsToken
        case replies(String)
    }

    let revokeReceived = Gate()
    let release = Gate()
    private let script: Script
    private let holding: String?
    private let written = Mutex<[String]>([])
    private let inbox: AsyncStream<Result<WebSocketMessage, HostServiceError>>
    private let outbox: AsyncStream<Result<WebSocketMessage, HostServiceError>>.Continuation

    init(_ script: Script, holding: String? = nil) {
        self.script = script
        self.holding = holding
        (inbox, outbox) = AsyncStream.makeStream()
    }

    var sent: [String] { written.withLock { $0 } }

    func connect(to url: URL, bearerToken: String) async throws -> any WebSocketSession {
        if case .dialFails(let error) = script { throw error }
        return self
    }

    func send(_ text: String) async throws {
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        let type = message["type"] as? String ?? ""
        let requestID = message["request_id"] as? String ?? ""
        written.withLock { $0.append(type) }
        if type == holding { await release.wait() }
        if type == "hello" {
            let welcome = try String(contentsOf: FakeHostService.examplesDirectory.appending(path: "server.welcome.json"), encoding: .utf8)
            // 範例的版本太舊,裝置管理會被擋下。
            outbox.yield(.success(.text(welcome
                .replacingOccurrences(of: #""request_id":"r1""#, with: #""request_id":"\#(requestID)""#)
                .replacingOccurrences(of: #""host_service_version":"0.1.0""#, with: #""host_service_version":"\#(FakeHostService.currentVersion)""#))))
        }
        guard
            [
                "devices.revoke", "permission.answer", "question.answer", "device_approval.answer", "workspace.rename", "tab.rename",
                "tab.close", "workspace.close", "worktree.create",
            ].contains(type)
        else { return }
        await revokeReceived.open()
        switch script {
        case .sendFails(let error):
            throw error
        case .disconnects:
            outbox.yield(.failure(.connectionLost))
        case .rejectsToken:
            outbox.yield(.success(.text(#"{"type":"error","code":"device_token_revoked","message":"revoked"}"#)))
            outbox.yield(.success(.closed(code: HostServiceSession.unauthorizedCloseCode)))
        case .replies(let body):
            outbox.yield(.success(.text(#"{"request_id":"\#(requestID)",\#(body)}"#)))
        case .silent, .dialFails:
            break
        }
    }

    func receive() async throws -> WebSocketMessage {
        var iterator = inbox.makeAsyncIterator()
        guard let next = await iterator.next() else { throw HostServiceError.connectionLost }
        return try next.get()
    }

    func sendPing() async throws {}

    func close() async {}
}

/// 一次性的門:`open` 之後全部放行。
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// Workspace／Tab 改名、關閉與建立 worktree(#1735):與上面同一條判斷。
extension HostRequestOutcomeTests {
    enum Change: CaseIterable, Sendable {
        case renameWorkspace, renameTab, closeTab, closeWorkspace, worktree

        var operation: String {
            switch self {
            case .renameWorkspace: "workspace.rename"
            case .renameTab: "tab.rename"
            case .closeTab: "tab.close"
            case .closeWorkspace: "workspace.close"
            case .worktree: "worktree.create"
            }
        }
    }

    private static func changeError(_ change: Change, _ host: RevokeHost, deadlineFiresOnWrite: Bool = false) async -> (any Error)? {
        let connection = connection(host, deadlineFiresOnRevoke: deadlineFiresOnWrite)
        do {
            switch change {
            case .renameWorkspace: try await connection.renameWorkspace("w1", to: "a")
            case .renameTab: try await connection.renameTab("w1:t1", to: "a")
            case .closeTab: try await connection.closeTab("w1:t1")
            case .closeWorkspace: try await connection.closeWorkspace("w1")
            case .worktree: _ = try await connection.createWorktree(from: "w1", branch: "a")
            }
            return nil
        } catch {
            return error
        }
    }

    @Test("改動寫出後斷線:結果不明,只送一次", arguments: Change.allCases)
    func changeDisconnect(change: Change) async {
        let host = RevokeHost(.disconnects)
        let error = await Self.changeError(change, host)
        #expect((error as? HostRequestOutcomeUnknown)?.cause as? HostServiceError == .connectionLost)
        #expect(host.sent.filter { $0 == change.operation }.count == 1)
    }

    @Test("改動寫出後等回覆逾時:結果不明", arguments: Change.allCases)
    func changeTimeout(change: Change) async {
        let error = await Self.changeError(change, RevokeHost(.silent), deadlineFiresOnWrite: true)
        #expect((error as? HostRequestOutcomeUnknown)?.cause as? HerdrError == .deadlineExceeded)
    }

    @Test("改動還沒寫出就失敗:沒有送出", arguments: Change.allCases)
    func changeNotSent(change: Change) async {
        let host = RevokeHost(.dialFails(.unreachable))
        let error = await Self.changeError(change, host)
        #expect((error as? HostRequestNotSent)?.cause as? HostServiceError == .unreachable)
        #expect(!host.sent.contains(change.operation))
    }

    @Test("主機明確拒絕:照主機的原因", arguments: Change.allCases)
    func changeRejected(change: Change) async {
        let error = await Self.changeError(change, RevokeHost(.replies(#""type":"error","code":"herdr_error","herdr_code":"nope","message":"no""#)))
        #expect(error as? HerdrError == .herdr(code: "nope", message: "no"))
    }

    @Test("主機重啟前沒做完(request_interrupted):結果不明", arguments: Change.allCases)
    func changeInterrupted(change: Change) async {
        let error = await Self.changeError(change, RevokeHost(.replies(#""type":"error","code":"request_interrupted","message":"no""#)))
        #expect(error is HostRequestOutcomeUnknown)
    }
}
