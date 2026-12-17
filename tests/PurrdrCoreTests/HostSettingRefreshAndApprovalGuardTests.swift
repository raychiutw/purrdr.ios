import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 讀取序號(#1065):並發的重讀只有最後開始的那一次可以寫回,較早開始、較晚回來的結果丟棄。
@Suite("設定項讀取序號")
struct HostSettingRefreshSequenceTests {
    @Test("只有最後開始的讀取算數")
    func onlyLatestIsCurrent() {
        var sequence = HostSettingRefreshSequence()
        let first = sequence.begin()
        #expect(sequence.isCurrent(first))
        let second = sequence.begin()
        #expect(!sequence.isCurrent(first))
        #expect(sequence.isCurrent(second))
    }
}

/// Claude Code hook 設定的並發重讀與唯讀判斷(#1065;Codex 標題、Antigravity 的唯讀判斷各在自己的測試)。
@MainActor
@Suite("設定項:並發重讀與唯讀判斷", .timeLimit(.minutes(1)))
struct HostSettingConcurrentRefreshTests {
    private final class Script: Sendable {
        private let count = Mutex<Int>(0)
        let gate: AsyncStream<Void>
        private let release: AsyncStream<Void>.Continuation

        init() {
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            gate = stream
            release = continuation
        }

        var calls: Int { count.withLock { $0 } }

        func nextCall() -> Int {
            count.withLock { value -> Int in
                value += 1
                return value
            }
        }

        func releaseFirst() { release.yield(()) }
    }

    private struct Connection: ForwardingHostConnection, ClaudeHooksManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let script: Script
        var readOnlyFails = false

        func isReadOnlyDevice() async throws -> Bool {
            if readOnlyFails { throw HostServiceError.connectionLost }
            return false
        }

        /// 第一次呼叫卡住直到放行,回舊狀態(沒裝);之後的呼叫立刻回新狀態(已裝)。
        func claudeHooksState() async throws -> ClaudeHooksState {
            let call = script.nextCall()
            if call == 1 {
                for await _ in script.gate { break }
                return ClaudeHooksState(isActive: false, claudeFound: true)
            }
            return ClaudeHooksState(isActive: true, claudeFound: true)
        }

        func installClaudeHooks() async throws -> ClaudeHooksState { ClaudeHooksState(isActive: true, claudeFound: true) }
        func removeClaudeHooks() async throws -> ClaudeHooksState { ClaudeHooksState(isActive: false, claudeFound: true) }
    }

    @Test("下拉重新整理與補讀並發:較早開始、較晚回來的舊結果不蓋掉新結果")
    func staleRefreshDoesNotOverwriteNewer() async {
        let script = Script()
        let model = ClaudeHooksSettingsModel(connection: Connection(script: script))
        let installed = ClaudeHooksState(isActive: true, claudeFound: true)

        let early = Task { await model.refresh() }
        await pollWhile(interval: .milliseconds(10)) { script.calls == 0 }
        await model.refresh()
        #expect(model.content == .loaded(installed))

        script.releaseFirst()
        await early.value

        #expect(model.content == .loaded(installed), "舊的讀取回來也不能改回沒裝")
    }

    @Test("讀不到是不是唯讀裝置:Claude Code hook 先當可寫(三個設定項一致)")
    func claudeProbeFailureIsTreatedAsWritable() async {
        let script = Script()
        script.releaseFirst()
        let model = ClaudeHooksSettingsModel(connection: Connection(script: script, readOnlyFails: true))

        await model.refresh()

        #expect(!model.isReadOnly)
        guard case .loaded = model.content else {
            Issue.record("應讀得到:\(model.content)")
            return
        }
    }
}

/// 核准送出的在途保護(#1065):連點不送兩次,第二次不誤報「已結束」。
@MainActor
@Suite("新裝置核准:連點保護", .timeLimit(.minutes(1)))
struct DeviceApprovalInFlightTests {
    private final class SlowHost: DeviceApprovalHosting {
        let answers = Mutex<Int>(0)
        let gate: AsyncStream<Void>
        private let release: AsyncStream<Void>.Continuation
        private let continuation = Mutex<AsyncThrowingStream<DeviceApprovalUpdate, any Error>.Continuation?>(nil)

        init() {
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            gate = stream
            release = continuation
        }

        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { feature.isAdvertised(in: ["device_approval"]) }
        func isReadOnlyDevice() async throws -> Bool { false }
        func subscribeToDeviceApprovals() async throws -> AsyncThrowingStream<DeviceApprovalUpdate, any Error> {
            let (stream, continuation) = AsyncThrowingStream<DeviceApprovalUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            return stream
        }
        func answerDeviceApproval(id: String, approve: Bool, verificationCode: String?) async throws -> HostServiceProtocol.DeviceApprovalStatus {
            answers.withLock { $0 += 1 }
            for await _ in gate { break }
            return approve ? .approved : .denied
        }
        func push(_ update: DeviceApprovalUpdate) { continuation.withLock { $0 }?.yield(update) }
        func releaseAnswer() { release.yield(()) }
    }

    @Test("第一次還在等主機回應時再按一次:不再送、不是 closed,第一次完成後請求離開清單")
    func secondTapWhileSendingIsIgnored() async {
        let host = SlowHost()
        let model = DeviceApprovalsModel(host: host)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await pollWhile(interval: .milliseconds(10)) { !model.readOnlyKnown }
        await pollWhile(interval: .milliseconds(10)) {
            host.push(.snapshot([DeviceApprovalsModelTests.request("a")]))
            return !model.isLive
        }

        let first = Task { await model.approve(id: "a", code: "123456") }
        await pollWhile(interval: .milliseconds(10)) { host.answers.withLock { $0 } == 0 }
        let second = await model.approve(id: "a", code: "123456")

        #expect(second == .inProgress)
        #expect(model.endedNotice == nil, "連點不能顯示「已結束」")
        host.releaseAnswer()
        #expect(await first.value == .approved)
        #expect(host.answers.withLock { $0 } == 1, "只送出一次")
        #expect(model.pending.isEmpty)
    }
}
