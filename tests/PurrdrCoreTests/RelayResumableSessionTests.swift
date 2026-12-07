import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 中繼模式斷線後的序號補送與去重(#982、purrdr.host ADR-0029):對假主機(照規格扮演主機端的序號與重送緩衝)跑,
/// 不連網路、不加密。斷線瞬間連續送訊息,驗證不漏、不重複。
@Suite("中繼接回:斷線補送、去重與重新同步", .timeLimit(.minutes(1)))
struct RelayResumableSessionTests {
    /// 可手動撥快的時鐘(重送緩衝的保留時間、重連期限)。
    final class TestClock: Sendable {
        private let base = ContinuousClock.now
        private let offset = Mutex(Duration.zero)
        var now: ContinuousClock.Instant { base.advanced(by: offset.withLock { $0 }) }
        func advance(_ duration: Duration) { offset.withLock { $0 += duration } }
    }

    /// 背景一直讀 `receive()` 的上層(`HostServiceSession` 的角色)。
    actor Reader {
        enum Ending { case closed(Int?), failed(any Error) }
        private(set) var texts: [String] = []
        private(set) var ending: Ending?

        func run(_ session: RelayResumableSession) async {
            do {
                while true {
                    switch try await session.receive() {
                    case .text(let text): texts.append(text)
                    case .closed(let code):
                        ending = .closed(code)
                        return
                    }
                }
            } catch {
                ending = .failed(error)
            }
        }

        var failure: (any Error)? {
            if case .failed(let error)? = ending { return error }
            return nil
        }

        var closedCode: Int?? {
            if case .closed(let code)? = ending { return .some(code) }
            return nil
        }
    }

    struct Rig {
        let network: FakeResumeNetwork
        let session: RelayResumableSession
        let sleeper: RecordingSleeper
        let clock: TestClock
        let reader: Reader
        let task: Task<Void, Never>

        func stop() async {
            task.cancel()
            await session.close()
        }
    }

    private func makeRig(
        settings: RelayReplaySettings = RelayReplaySettings(), network: FakeResumeNetwork = FakeResumeNetwork(),
        pongTimeout: Duration = RelayResumableSession.pongTimeout
    ) async throws -> Rig {
        let clock = TestClock()
        let sleeper = RecordingSleeper(fires: { _ in true })
        let id = RelaySessionID.random()
        let first = try await network.establish(RelayResumeRequest(sessionID: id, lastReceivedSeq: 0))
        let session = RelayResumableSession(
            first: first, sessionID: id, settings: settings, now: { clock.now }, sleep: sleeper.sleep,
            pongTimeout: pongTimeout,
            reestablish: { request in try await network.establish(request) })
        let reader = Reader()
        let task = Task { await reader.run(session) }
        return Rig(network: network, session: session, sleeper: sleeper, clock: clock, reader: reader, task: task)
    }

    private func texts(_ prefix: String, _ range: ClosedRange<Int>) -> [String] { range.map { "\(prefix)\($0)" } }

    // MARK: - 平常

    @Test("沒斷線:送出的訊息主機收到一次、依序;主機送的 app 收到一次、依序;沒有重連")
    func noReconnectWhenNothingDrops() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }

        for text in texts("m", 1...3) { try await rig.session.send(text) }
        for text in texts("h", 1...3) { rig.network.hostPush(text) }

        try await waitUntil { await rig.reader.texts.count == 3 && rig.network.host.delivered.count == 3 }
        #expect(rig.network.host.delivered == texts("m", 1...3))
        #expect(rig.network.host.arrivals == [1, 2, 3])
        #expect(await rig.reader.texts == texts("h", 1...3))
        #expect(rig.network.connections == 1)
    }

    // MARK: - 斷線瞬間連續送訊息

    @Test("斷線瞬間連續送訊息(重連還沒成功):不丟錯、重連後以原序號補送,主機不漏不重複")
    func burstDuringTheGapIsNeitherLostNorDuplicated() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        for text in texts("m", 1...2) { try await rig.session.send(text) }
        try await waitUntil { rig.network.host.delivered.count == 2 }

        rig.network.pause()
        rig.network.drop(code: 1006, silent: true)
        // 重連卡住的期間連續送:只進緩衝,不丟錯。
        try await waitUntil { rig.network.requests.count == 2 }
        for text in texts("m", 3...8) { try await rig.session.send(text) }
        rig.network.resume()

        try await waitUntil { rig.network.host.delivered.count == 8 }
        #expect(rig.network.host.delivered == texts("m", 1...8))
        // 沿用原序號:主機看到的序號從 1 連續到 8,沒有缺號、沒有重複。
        #expect(rig.network.host.arrivals == Array(1...8))
        #expect(rig.network.host.gapsSeen == 0)
        #expect(rig.network.host.duplicatesSeen == 0)
        // 重連請求帶同一個 session id 與最後收到的序號。
        let requests = rig.network.requests
        #expect(requests.count == 2)
        #expect(requests[1].sessionID == requests[0].sessionID)
        #expect(requests[1].lastReceivedSeq == 0)
    }

    @Test("寫進已死的連線(沒報錯、資料丟失)的訊息,重連後也補回來")
    func messagesWrittenIntoADeadLinkAreReplayed() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        try await rig.session.send("m1")
        try await waitUntil { rig.network.host.delivered.count == 1 }

        // 中繼回收連線:app 還沒收到 closed 就先寫了 m2、m3(主機端靜靜丟掉)。
        rig.network.pause()
        rig.network.drop(code: 1006, silent: true)
        try await rig.session.send("m2")
        try await rig.session.send("m3")
        rig.network.resume()

        try await waitUntil { rig.network.host.delivered.count == 3 }
        #expect(rig.network.host.delivered == ["m1", "m2", "m3"])
        #expect(rig.network.host.arrivals == [1, 2, 3])
        #expect(rig.network.host.duplicatesSeen == 0)
    }

    @Test("寫入失敗(連線已斷)也一樣:不丟錯,重連後補送")
    func failingWritesAreBufferedToo() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.pause()
        rig.network.drop(code: 1006, silent: false)

        try await rig.session.send("m1")
        try await rig.session.send("m2")
        rig.network.resume()

        try await waitUntil { rig.network.host.delivered.count == 2 }
        #expect(rig.network.host.delivered == ["m1", "m2"])
        #expect(rig.network.host.arrivals == [1, 2])
    }

    // MARK: - 主機送的:補送與去重

    @Test("斷線期間主機送的訊息:重連後補送,app 只收到一次;主機不管 app 回報的序號全部重送時也一樣")
    func hostMessagesAreReplayedAndDeduplicated() async throws {
        let network = FakeResumeNetwork()
        network.setBehavior(.init(replaysEverythingUnacknowledged: true))
        let rig = try await makeRig(network: network)
        defer { Task { await rig.stop() } }
        network.hostPush("h1")
        network.hostPush("h2")
        try await waitUntil { await rig.reader.texts.count == 2 }

        network.pause()
        network.drop(code: 1006, silent: true)
        network.hostPush("h3")
        network.hostPush("h4")
        network.resume()

        try await waitUntil { await rig.reader.texts.count == 4 }
        // 主機重送了 h1、h2(沒被 ack),序號比 app 預期的小:丟掉,不重複顯示。
        #expect(await rig.reader.texts == ["h1", "h2", "h3", "h4"])
        // 重連請求回報 app 連續收到的序號。
        #expect(network.requests.last?.lastReceivedSeq == 2)
    }

    @Test("收滿 16 則補送 ack,主機才能丟掉緩衝;心跳也會補送還沒確認的 ack")
    func acknowledgesWhatItReceived() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        for text in texts("h", 1...16) { rig.network.hostPush(text) }
        try await waitUntil { rig.network.host.lastAck == 16 }

        rig.network.hostPush("h17")
        try await waitUntil { await rig.reader.texts.count == 17 }
        #expect(rig.network.host.lastAck == 16)
        try await rig.session.sendPing()
        try await waitUntil { rig.network.host.lastAck == 17 }
    }

    // MARK: - 補不回來:重新同步

    @Test("主機不認得這個 session(重啟):丟 connectionLost,上層重新連線重新同步;之後送出也丟 connectionLost")
    func unknownSessionFallsBackToResync() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        try await rig.session.send("m1")
        try await waitUntil { rig.network.host.delivered.count == 1 }

        rig.network.forgetSessions()
        rig.network.drop()

        try await waitUntil { await rig.reader.failure != nil }
        #expect(await rig.reader.failure as? HostServiceError == .connectionLost)
        await #expect(throws: HostServiceError.connectionLost) { try await rig.session.send("m2") }
    }

    @Test("重送緩衝被丟掉(超過則數上限)補不回來:丟 connectionLost,不卡住")
    func overflowedBufferFallsBackToResync() async throws {
        let rig = try await makeRig(settings: RelayReplaySettings(frames: 2))
        defer { Task { await rig.stop() } }
        rig.network.pause()
        rig.network.drop()
        try await waitUntil { rig.network.requests.count == 2 }
        for text in texts("m", 1...5) { try await rig.session.send(text) }
        rig.network.resume()

        try await waitUntil { await rig.reader.failure != nil }
        #expect(await rig.reader.failure as? HostServiceError == .connectionLost)
        #expect(rig.network.host.delivered.isEmpty)
    }

    @Test("斷線超過保留時間才重連上:緩衝已過期,補不回來,丟 connectionLost")
    func expiredBufferFallsBackToResync() async throws {
        let rig = try await makeRig(settings: RelayReplaySettings(retention: .seconds(30)))
        defer { Task { await rig.stop() } }
        try await rig.session.send("m1")
        try await waitUntil { rig.network.host.delivered.count == 1 }
        rig.network.pause()
        rig.network.drop()
        try await waitUntil { rig.network.requests.count == 2 }
        try await rig.session.send("m2")
        rig.clock.advance(.seconds(31))
        rig.network.resume()

        try await waitUntil { await rig.reader.failure != nil }
        #expect(await rig.reader.failure as? HostServiceError == .connectionLost)
    }

    // MARK: - 重連的重試

    @Test("重連暫時失敗:退避重試(0.5、1、2 秒)後成功,訊息不漏")
    func retriesWithBackoff() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.failNextConnections(with: [HostServiceError.unreachable, RelayConnectionError.deviceLimit, HostServiceError.unreachable])
        try await rig.session.send("m1")
        try await waitUntil { rig.network.host.delivered.count == 1 }

        rig.network.drop()
        try await rig.session.send("m2")

        try await waitUntil { rig.network.host.delivered.count == 2 }
        #expect(rig.network.host.delivered == ["m1", "m2"])
        #expect(await rig.sleeper.requested == [.milliseconds(500), .milliseconds(1000), .milliseconds(2000)])
    }

    @Test("一直連不上:嘗試次數有上限,之後丟 connectionLost(不無限重試)")
    func givesUpAfterTheAttemptLimit() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.failNextConnections(with: Array(repeating: HostServiceError.unreachable, count: 100))

        rig.network.drop()

        try await waitUntil { await rig.reader.failure != nil }
        #expect(await rig.reader.failure as? HostServiceError == .connectionLost)
        #expect(rig.network.requests.count == 1 + RelayResumableSession.maximumReconnectAttempts)
        #expect(await rig.sleeper.requested.count == RelayResumableSession.maximumReconnectAttempts - 1)
    }

    @Test("額度用完、沒開通、配對失效、裝置已滿、握手被拒、4429:不重試,錯誤原樣交給上層", arguments: [
        RelayConnectionError.quotaExhausted, .notEnabled, .pairingInvalid, .deviceLimit, .handshakeFailed,
        .unsupportedSuite, .unsupportedResumeVersion, .closed(code: 4429),
    ])
    func fatalErrorsAreNotRetried(error: RelayConnectionError) async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.failNextConnections(with: [error])

        rig.network.drop()

        try await waitUntil { await rig.reader.failure != nil }
        #expect(await rig.reader.failure as? RelayConnectionError == error)
        #expect(await rig.sleeper.requested.isEmpty)
    }

    @Test("主機忙(relay_overloaded)與一般的關閉碼可以重試:退避後接回,不丟錯")
    func retryableErrorsAreRetried() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.failNextConnections(with: [RelayConnectionError.overloaded, RelayConnectionError.closed(code: 1006)])

        rig.network.drop()

        try await waitUntil { rig.network.connections == 2 }
        #expect(await rig.sleeper.requested.count == 2)
        #expect(await rig.reader.failure == nil)
    }

    @Test("取消穿過重連迴圈:不當成可重試")
    func cancellationIsNotRetried() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.failNextConnections(with: [CancellationError()])

        rig.network.drop()

        try await waitUntil { await rig.reader.failure != nil }
        #expect(await rig.reader.failure is CancellationError)
        #expect(await rig.sleeper.requested.isEmpty)
    }

    @Test("拿不到中繼網址(後台尚未開通):不重試")
    func missingRelayURLIsNotRetried() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.failNextConnections(with: [RelayEndpointError.notProvisioned])

        rig.network.drop()

        try await waitUntil { await rig.reader.failure != nil }
        #expect(await rig.reader.failure as? RelayEndpointError == .notProvisioned)
    }

    // MARK: - 什麼算斷線

    @Test("主機離線通知(peer down)也重連")
    func peerDownReconnects() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }

        rig.network.deliverControl(#"{"type":"peer","state":"down"}"#)

        try await waitUntil { rig.network.requests.count == 2 }
        try await rig.session.send("m1")
        try await waitUntil { rig.network.host.delivered == ["m1"] }
    }

    @Test("中繼的明確結束(額度用完 4429)不重連,原樣交給上層")
    func explicitCloseIsNotRecycled() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }

        rig.network.drop(code: 4429)

        try await waitUntil { await rig.reader.closedCode != nil }
        #expect(await rig.reader.closedCode == .some(4429))
        #expect(rig.network.connections == 1)
    }

    @Test("斷線重連期間心跳不丟錯(重連自己有期限)")
    func heartbeatDuringReconnectDoesNotFail() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.stop() } }
        rig.network.pause()
        rig.network.drop()
        try await waitUntil { rig.network.requests.count == 2 }

        try await rig.session.sendPing()

        rig.network.resume()
    }

    @Test("心跳等不到 pong(半開連線):逾時就關掉這條線並重連,訊息補送、不丟錯")
    func missingPongTriggersReconnect() async throws {
        let rig = try await makeRig(pongTimeout: .milliseconds(100))
        defer { Task { await rig.stop() } }
        rig.network.wires[0].stallPings()
        try await rig.session.send("m1")
        try await waitUntil { rig.network.host.delivered == ["m1"] }

        try await rig.session.sendPing()

        // 這條線被關掉、以同一個 session id 重連;之後送的訊息主機收得到。
        #expect(rig.network.wires[0].closedByApp)
        try await waitUntil { rig.network.requests.count == 2 }
        try await rig.session.send("m2")
        try await waitUntil { rig.network.host.delivered == ["m1", "m2"] }
        #expect(await rig.reader.failure == nil)
    }

    @Test("pong 有回來:不重連")
    func pongKeepsTheLink() async throws {
        let rig = try await makeRig(pongTimeout: .milliseconds(100))
        defer { Task { await rig.stop() } }

        try await rig.session.sendPing()

        #expect(rig.network.wires[0].pings == 1)
        #expect(!rig.network.wires[0].closedByApp)
        #expect(rig.network.requests.count == 1)
    }

    @Test("心跳被取消(上層逾時結束連線)時 sendPing 立刻丟取消,不當成斷線")
    func cancelledPingThrowsCancellation() async throws {
        let rig = try await makeRig(pongTimeout: .seconds(3600))
        defer { Task { await rig.stop() } }
        rig.network.wires[0].stallPings()

        let ping = Task { try await rig.session.sendPing() }
        try await waitUntil { rig.network.wires[0].pings == 1 }
        ping.cancel()

        await #expect(throws: CancellationError.self) { try await ping.value }
        #expect(!rig.network.wires[0].closedByApp)
    }

    @Test("主動關閉:不再重連,收訊結束")
    func closeStopsReconnecting() async throws {
        let rig = try await makeRig()
        rig.network.pause()
        rig.network.drop()
        try await waitUntil { rig.network.requests.count == 2 }

        await rig.session.close()
        rig.network.resume()

        try await waitUntil { await rig.reader.closedCode != nil }
        #expect(rig.network.requests.count == 2)
        #expect(rig.network.wires.last?.closedByApp == true)
        await rig.stop()
    }
}
