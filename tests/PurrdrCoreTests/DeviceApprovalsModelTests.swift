import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 核准端的畫面 model(#904):只有已核准且非唯讀的裝置能核准;核准要輸入新裝置畫面上的驗證碼;別處先處理時請求消失。
@MainActor
@Suite("新裝置核准 model")
struct DeviceApprovalsModelTests {
    final class FakeApprovalHost: DeviceApprovalHosting {
        let features: [String]
        let readOnly: Bool
        /// 讀不到宣告的能力(`hostAdvertises` 回 `nil`):重連途中、連不上。
        let capabilitiesUnknown = Mutex<Bool>(false)
        let answerError = Mutex<(any Error)?>(nil)
        let beforeAnswer = Mutex<(@Sendable () async throws -> Void)?>(nil)
        let reread = Mutex<[DeviceApprovalRequest]?>(nil)
        let rereads = Mutex<Int>(0)
        func pendingDeviceApprovals() async throws -> [DeviceApprovalRequest] {
            rereads.withLock { $0 += 1 }
            guard let pending = reread.withLock({ $0 }) else { throw HostServiceError.unreachable }
            return pending
        }
        let answers = Mutex<[(id: String, approve: Bool, code: String?)]>([])
        let subscriptions = Mutex<Int>(0)
        private let continuation = Mutex<AsyncThrowingStream<DeviceApprovalUpdate, any Error>.Continuation?>(nil)

        init(features: [String] = ["device_approval"], readOnly: Bool = false) {
            self.features = features
            self.readOnly = readOnly
        }

        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { capabilitiesUnknown.withLock { $0 } ? nil : feature.isAdvertised(in: features) }
        func isReadOnlyDevice() async throws -> Bool { readOnly }
        func subscribeToDeviceApprovals() async throws -> AsyncThrowingStream<DeviceApprovalUpdate, any Error> {
            let (stream, continuation) = AsyncThrowingStream<DeviceApprovalUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscriptions.withLock { $0 += 1 }
            return stream
        }
        func answerDeviceApproval(id: String, approve: Bool, verificationCode: String?) async throws -> HostServiceProtocol.DeviceApprovalStatus {
            answers.withLock { $0.append((id, approve, verificationCode)) }
            if let hook = beforeAnswer.withLock({ $0 }) { try await hook() }
            if let error = answerError.withLock({ $0 }) { throw error }
            return approve ? .approved : .denied
        }
        func push(_ update: DeviceApprovalUpdate) { continuation.withLock { $0 }?.yield(update) }
        /// 結束訂閱串流(模擬連線中斷)。
        func endSubscription() { continuation.withLock { $0 }?.finish() }
    }

    static func request(_ id: String, name: String = "Ray 的 iPad") -> DeviceApprovalRequest {
        DeviceApprovalRequest(id: id, deviceName: name, isReadOnly: false, requestedAt: "2026-12-06T10:00:00Z", expiresAt: "2026-12-06T10:10:00Z")
    }

    private static func observe(_ model: DeviceApprovalsModel, host: FakeApprovalHost, pending: [DeviceApprovalRequest] = []) async throws -> Task<Void, Never> {
        let task = Task { await model.observe() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == 0 && !model.isSettledWithoutSubscription }
        if host.subscriptions.withLock({ $0 }) > 0 {
            host.push(.snapshot(pending))
            try await pollWhile { !model.isLive }
        }
        return task
    }

    @Test("推來新裝置:出現在待核准清單,別處處理後消失")
    func openedThenClosed() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }
        #expect(model.pending.map(\.id) == ["a"])

        host.push(.opened(Self.request("b")))
        try await pollWhile { model.pending.count < 2 }
        #expect(model.pending.map(\.id) == ["a", "b"])

        host.push(.closed(id: "a", outcome: .approved))
        try await pollWhile { model.pending.count > 1 }
        #expect(model.pending.map(\.id) == ["b"])
    }

    @Test("同一筆重送(opened 兩次)只留一筆")
    func duplicateOpenedIsDeduplicated() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host)
        defer { task.cancel() }

        host.push(.opened(Self.request("a")))
        host.push(.opened(Self.request("a")))
        host.push(.opened(Self.request("z")))
        try await pollWhile { model.pending.count < 2 }

        #expect(model.pending.map(\.id) == ["a", "z"])
    }

    @Test("核准:驗證碼不是 6 位數字就不送出")
    func invalidCodeIsNotSent() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }

        for bad in ["", "12345", "1234567", "12a456", "１２３４５６"] {
            #expect(await model.approve(id: "a", code: bad) == .invalidCode)
        }
        #expect(host.answers.withLock { $0 }.isEmpty)
        #expect(model.pending.map(\.id) == ["a"])
    }

    @Test("核准:送出驗證碼、成功後從清單拿掉")
    func approveSendsCodeAndRemoves() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }

        #expect(await model.approve(id: "a", code: "482913") == .approved)

        let sent = host.answers.withLock { $0 }
        #expect(try sent.count == 1 && sent.element(at: 0).id == "a" && sent.element(at: 0).approve && sent.element(at: 0).code == "482913")
        #expect(model.pending.isEmpty)
    }

    @Test("拒絕:不需要驗證碼、成功後從清單拿掉")
    func denyNeedsNoCode() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }

        #expect(await model.deny(id: "a") == .denied)

        #expect(host.answers.withLock { $0 }.first?.approve == false)
        #expect(model.pending.isEmpty)
    }

    @Test("驗證碼不符:請求仍留著,可再輸入")
    func codeMismatchKeepsRequest() async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = DeviceApprovalError.codeMismatch }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }

        #expect(await model.approve(id: "a", code: "000000") == .codeMismatch)
        #expect(model.pending.map(\.id) == ["a"])
    }

    @Test("請求已結束:拿掉並回報 closed")
    func closedRemovesRequest() async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = DeviceApprovalError.closed }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }

        #expect(await model.deny(id: "a") == .closed)
        #expect(model.pending.isEmpty)
    }

    @Test("唯讀裝置:不訂閱、沒有可核准的請求、答了也不送出")
    func readOnlyDeviceHasNoApprovalActions() async throws {
        let host = FakeApprovalHost(readOnly: true)
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host)
        defer { task.cancel() }

        #expect(model.availability == .readOnly)
        #expect(host.subscriptions.withLock { $0 } == 0)
        #expect(model.actionable.isEmpty)
        #expect(await model.deny(id: "a") == .blocked(.readOnly))
        #expect(host.answers.withLock { $0 }.isEmpty)
    }

    @Test("主機服務沒有 device_approval:不支援,不訂閱")
    func unsupportedHost() async throws {
        let host = FakeApprovalHost(features: [])
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host)
        defer { task.cancel() }

        #expect(model.availability == .unsupported)
        #expect(host.subscriptions.withLock { $0 } == 0)
    }

    @Test("驗證碼錯到被主機作廢:說明「輸入錯太多次」,請求拿掉")
    func tooManyWrongCodesExplainsTurnedAway() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a", name: "Ray 的 iPad")])
        defer { task.cancel() }

        host.answerError.withLock { $0 = DeviceApprovalError.codeMismatch }
        #expect(await model.approve(id: "a", code: "000001") == .codeMismatch)
        #expect(model.endedNotice == nil)
        // 第 5 次猜錯後主機作廢這筆,之後再答回 closed。
        host.answerError.withLock { $0 = DeviceApprovalError.closed }
        #expect(await model.approve(id: "a", code: "000002") == .closed)

        #expect(model.endedNotice == .tooManyWrongCodes(deviceName: "Ray 的 iPad"))
        #expect(model.pending.isEmpty)
    }

    @Test("主機先推 closed(denied):猜錯過的請求也說明輸入錯太多次")
    func closedPushAfterMismatchExplains() async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = DeviceApprovalError.codeMismatch }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a", name: "Ray 的 iPad")])
        defer { task.cancel() }
        _ = await model.approve(id: "a", code: "000001")

        host.push(.closed(id: "a", outcome: .denied))
        try await pollWhile { !model.pending.isEmpty }

        #expect(model.endedNotice == .tooManyWrongCodes(deviceName: "Ray 的 iPad"))
    }

    @Test("沒猜錯過就被結束(別處先處理或作廢):說明「這個請求已經結束」;別的請求結束不打擾")
    func closedWithoutMismatchExplainsAlreadyEnded() async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = DeviceApprovalError.closed }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a"), Self.request("b")])
        defer { task.cancel() }

        host.push(.closed(id: "b", outcome: .approved))
        try await pollWhile { model.pending.count > 1 }
        #expect(model.endedNotice == nil)

        #expect(await model.deny(id: "a") == .closed)
        #expect(model.endedNotice == .alreadyEnded)
        model.dismissEndedNotice()
        #expect(model.endedNotice == nil)
    }

    // MARK: - 點通知能不能開核准畫面(#1016):唯讀判斷讀到之前一律不能

    /// `isReadOnlyDevice()` 可以卡住或丟錯的主機。
    final class SlowReadOnlyHost: DeviceApprovalHosting {
        let failsReadOnly: Bool
        let started = Mutex<Bool>(false)
        private let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)

        init(failsReadOnly: Bool = false) { self.failsReadOnly = failsReadOnly }

        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { feature.isAdvertised(in: ["device_approval"]) }
        func isReadOnlyDevice() async throws -> Bool {
            if failsReadOnly { throw HostServiceError.unreachable }
            started.withLock { $0 = true }
            await withCheckedContinuation { continuation in gate.withLock { $0 = continuation } }
            return true
        }
        func subscribeToDeviceApprovals() async throws -> AsyncThrowingStream<DeviceApprovalUpdate, any Error> {
            AsyncThrowingStream { $0.finish() }
        }
        func answerDeviceApproval(id: String, approve: Bool, verificationCode: String?) async throws -> HostServiceProtocol.DeviceApprovalStatus {
            .approved
        }
        func release() { gate.withLock { $0 }?.resume(); gate.withLock { $0 = nil } }
    }

    @Test("features 已讀到、唯讀還在 await:不能開核准畫面;讀到唯讀後仍不能")
    func notificationTapWaitsForReadOnlyAnswer() async throws {
        let host = SlowReadOnlyHost()
        let model = DeviceApprovalsModel(host: host)
        let task = Task { await model.observe() }
        try await pollWhile { !host.started.withLock { $0 } }
        #expect(model.advertised != nil)
        #expect(!model.canOpenFromNotification)
        host.release()
        await task.value
        #expect(model.isReadOnly)
        #expect(!model.canOpenFromNotification)
    }

    @Test("已知支援後重連讀不到能力(nil):核准請求仍在、仍可答")
    func knownCapabilitySurvivesAFailedReread() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let first = try await Self.observe(model, host: host, pending: [Self.request("a1")])
        #expect(model.pending.map(\.id) == ["a1"])
        host.endSubscription()
        await first.value

        host.capabilitiesUnknown.withLock { $0 = true }
        let second = Task { await model.observe() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) < 2 }
        host.push(.snapshot([Self.request("a1")]))
        try await pollWhile { !model.isLive }

        #expect(model.advertised == true)
        #expect(model.availability != .unsupported)
        #expect(model.pending.map(\.id) == ["a1"])
        second.cancel()
    }

    @Test("isReadOnlyDevice 丟錯:視為未知,不能開核准畫面")
    func notificationTapIgnoresFailedReadOnlyRead() async {
        let model = DeviceApprovalsModel(host: SlowReadOnlyHost(failsReadOnly: true))
        await model.observe()
        #expect(model.advertised != nil)
        #expect(!model.canOpenFromNotification)
    }

    @Test("離線(訂閱中斷)但已知非唯讀且支援:仍可開核准畫面(畫面自己說明離線)")
    func notificationTapOpensWhileOffline() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host)
        host.endSubscription()
        await task.value
        #expect(model.availability == .offline)
        #expect(model.canOpenFromNotification)
    }

    @Test("主機服務不支援核准:不能開核准畫面")
    func notificationTapIgnoresUnsupportedHost() async {
        let host = FakeApprovalHost(features: [])
        let model = DeviceApprovalsModel(host: host)
        await model.observe()
        #expect(model.availability == .unsupported)
        #expect(!model.canOpenFromNotification)
    }

    @Test("唯讀判斷讀到、非唯讀、主機服務支援:可以開核准畫面")
    func notificationTapOpensWhenKnownNotReadOnly() async throws {
        let host = FakeApprovalHost()
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host)
        #expect(model.canOpenFromNotification)
        task.cancel()
    }

    // MARK: 答覆結果不明(#1648)

    private static let unknownOutcome = HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost)

    private static func answer(_ model: DeviceApprovalsModel, approve: Bool, id: String = "a") async -> DeviceApprovalsModel.AnswerOutcome {
        approve ? await model.approve(id: id, code: "482913") : await model.deny(id: id)
    }

    /// 送出結果不明的一支 model:`a`、`b` 兩筆在等,答的是 `a`。
    private static func unconfirmed(approve: Bool = true) async throws -> (DeviceApprovalsModel, FakeApprovalHost, Task<Void, Never>) {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = unknownOutcome }
        let model = DeviceApprovalsModel(host: host)
        let task = try await observe(model, host: host, pending: [request("a"), request("b")])
        _ = await answer(model, approve: approve)
        return (model, host, task)
    }

    private static func disconnect(_ model: DeviceApprovalsModel, host: FakeApprovalHost, _ task: Task<Void, Never>) async {
        host.endSubscription()
        await task.value
    }

    private static func reconnect(
        _ model: DeviceApprovalsModel, host: FakeApprovalHost, pending: [DeviceApprovalRequest]
    ) async throws -> Task<Void, Never> {
        let subscriptions = host.subscriptions.withLock { $0 }
        let task = Task { await model.observe() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == subscriptions }
        host.push(.snapshot(pending))
        try await pollWhile { !model.isLive }
        return task
    }

    @Test("送出後沒收到回覆:說無法確認、請求留著、不自動重送", arguments: [true, false])
    func unknownOutcomeIsUnconfirmed(approve: Bool) async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = Self.unknownOutcome }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }

        #expect(await Self.answer(model, approve: approve) == .unconfirmed)
        #expect(model.isUnconfirmed("a"))
        #expect(model.pending.map(\.id) == ["a"])
        #expect(host.answers.withLock { $0.count } == 1)
    }

    @Test("沒送出就失敗:照舊是失敗,不算無法確認", arguments: [true, false])
    func unsentFailureStaysFailed(approve: Bool) async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = HostServiceError.unreachable }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }

        #expect(await Self.answer(model, approve: approve) == .failed)
        #expect(!model.isUnconfirmed("a"))
    }

    @Test("結果不明後斷線:那一筆留在畫面上;重連後主機仍在等可以再輸入")
    func unconfirmedRequestStaysWhileOffline() async throws {
        let (model, host, task) = try await Self.unconfirmed()
        await Self.disconnect(model, host: host, task)

        #expect(model.actionable.map(\.id) == ["a"])

        let again = try await Self.reconnect(model, host: host, pending: [Self.request("a")])
        defer { again.cancel() }
        host.answerError.withLock { $0 = nil }
        #expect(model.actionable.map(\.id) == ["a"])
        #expect(host.answers.withLock { $0.count } == 1)
        #expect(await model.approve(id: "a", code: "111111") == .approved)
    }

    @Test("結果不明,重連後主機已不在等:收掉")
    func unconfirmedRequestHandledIsRemoved() async throws {
        let (model, host, task) = try await Self.unconfirmed()
        await Self.disconnect(model, host: host, task)

        let again = try await Self.reconnect(model, host: host, pending: [])
        defer { again.cancel() }

        #expect(model.actionable.isEmpty)
        #expect(!model.isUnconfirmed("a"))
        #expect(model.endedNotice == .alreadyEnded)
    }

    @Test("送出途中就斷線:畫面留到結果出來")
    func inFlightRequestStaysWhileOffline() async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = Self.unknownOutcome }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        let whileSending = Mutex<[String]>([])
        host.beforeAnswer.withLock {
            $0 = { @Sendable in
                host.endSubscription()
                await task.value
                let ids = await model.actionable.map(\.id)
                whileSending.withLock { $0 = ids }
            }
        }

        _ = await model.approve(id: "a", code: "482913")

        #expect(whileSending.withLock { $0 } == ["a"])
    }

    @Test("使用者收起核准畫面或再答一次:不明狀態解除", arguments: [true, false])
    func unconfirmedIsClearedByDismissalOrRetry(answersAgain: Bool) async throws {
        let (model, host, task) = try await Self.unconfirmed()
        defer { task.cancel() }

        if answersAgain {
            host.answerError.withLock { $0 = DeviceApprovalError.codeMismatch }
            _ = await model.approve(id: "a", code: "111111")
        } else {
            model.dismissUnconfirmed("a")
        }

        #expect(!model.isUnconfirmed("a"))
    }

    @Test("主機的結束通知比斷線早到:不留下無法確認")
    func closedBeforeFailureLeavesNothing() async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = Self.unknownOutcome }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a")])
        defer { task.cancel() }
        host.beforeAnswer.withLock {
            $0 = { @Sendable in
                host.push(.closed(id: "a", outcome: .approved))
                try await waitUntil { await model.pending.isEmpty }
            }
        }

        _ = await model.approve(id: "a", code: "482913")

        #expect(!model.isUnconfirmed("a"))
    }

    @Test("逾時但沒斷線:重讀一次清單,仍在等就可再輸入,不在就收掉", arguments: [true, false])
    func timeoutRereadsOnce(stillPending: Bool) async throws {
        let host = FakeApprovalHost()
        host.answerError.withLock { $0 = HostRequestOutcomeUnknown(cause: HerdrError.deadlineExceeded) }
        host.reread.withLock { $0 = stillPending ? [Self.request("a")] : [] }
        let model = DeviceApprovalsModel(host: host)
        let task = try await Self.observe(model, host: host, pending: [Self.request("a"), Self.request("b")])
        defer { task.cancel() }

        _ = await model.approve(id: "a", code: "482913")
        await model.refreshing?.value

        #expect(model.actionable.map(\.id) == (stillPending ? ["a", "b"] : ["b"]))
        #expect(!model.isUnconfirmed("a"))
        #expect(model.endedNotice == (stillPending ? nil : .alreadyEnded))
        #expect(host.rereads.withLock { $0 } == 1)
        #expect(host.answers.withLock { $0.count } == 1)
    }
}
