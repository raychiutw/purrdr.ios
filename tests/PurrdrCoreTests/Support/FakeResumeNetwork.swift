import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization

/// 不加密的頻道(只在測試):明文框直接當密文。序號、補送與去重不依賴 Noise,所以不必握手就能驗證。
struct PlainFrameChannel: RelayFrameChannel {
    private var codec = RelayFrameCodec()

    mutating func seal(_ frame: RelayFrame) throws -> [Data] { try RelayFrameCodec.encode(frame) }
    mutating func open(_ ciphertext: Data) throws -> RelayFrame? { try codec.decode(ciphertext) }
}

/// 主機端的接回狀態(purrdr.host#ADR-0029,測試替身):每個 session id 一份,跨多次連線存活。
struct FakeHostSession {
    var sendBuffer = RelaySendBuffer()
    var receive = RelayReceiveState(now: ContinuousClock.now)
    /// 主機真正交給服務處理的 app 訊息(已去重、依序)。
    var delivered: [String] = []
    /// 每個到達的有序號框的序號(含重送的),看 app 重送時有沒有沿用原序號。
    var arrivals: [UInt64] = []
    var duplicatesSeen = 0
    var gapsSeen = 0
    var lastAck: UInt64 = 0
}

/// 假的中繼網路與主機(不連網路、不加密):照 purrdr.host#ADR-0029 扮演主機端的序號、重送緩衝與接回回覆,
/// 測試用它讓 app 的 `RelayResumableSession` 經歷斷線瞬間、補送與去重。
final class FakeResumeNetwork: Sendable {
    /// 重連時主機的行為。
    struct Behavior: Sendable {
        /// 補送時不管 app 回報的最後序號,把還沒被 ack 的全部重送一次(逼 app 去重)。
        var replaysEverythingUnacknowledged = false
    }

    private struct State {
        var sessions: [String: FakeHostSession] = [:]
        var wires: [FakeResumeWire] = []
        var current: FakeResumeWire?
        var requests: [RelayResumeRequest] = []
        var failures: [any Error] = []
        var paused = false
        var behavior = Behavior()
    }

    private let state = Mutex(State())

    // MARK: - 設定與記錄

    func setBehavior(_ behavior: Behavior) { state.withLock { $0.behavior = behavior } }
    /// 接下來的連線嘗試依序失敗(用完就恢復正常)。
    func failNextConnections(with errors: [any Error]) { state.withLock { $0.failures = errors } }
    /// 暫停連線:`establish` 一直等到 `resume()`(模擬斷線期間重連還沒成功)。
    func pause() { state.withLock { $0.paused = true } }
    func resume() { state.withLock { $0.paused = false } }
    /// 主機忘了所有 session(重啟):之後的接回都回 `resumed: false`。
    func forgetSessions() { state.withLock { $0.sessions = [:] } }

    var requests: [RelayResumeRequest] { state.withLock { $0.requests } }
    var connections: Int { state.withLock { $0.wires.count } }
    var isPaused: Bool { state.withLock { $0.paused } }
    var wires: [FakeResumeWire] { state.withLock { $0.wires } }
    /// 唯一(或最後一個)session 的主機端狀態。
    var host: FakeHostSession { state.withLock { $0.sessions.values.first ?? FakeHostSession() } }

    // MARK: - 連線

    /// `RelayResumableSession` 的 `reestablish`:協商接回,回傳新的一條線。
    func establish(_ request: RelayResumeRequest) async throws -> RelayEstablishedLink {
        // 先記下這次嘗試,再等(暫停期間測試看得到「重連已經開始」)。
        state.withLock { $0.requests.append(request) }
        await pollWhile { state.withLock { $0.paused } }
        let wire = FakeResumeWire(onAppFrame: { [self] wire, data in handle(data, from: wire, session: request.sessionID) })
        let (resumed, peerLast): (Bool, UInt64) = try state.withLock { state in
            if !state.failures.isEmpty { throw state.failures.removeFirst() }
            state.wires.append(wire)
            state.current = wire
            var session = state.sessions[request.sessionID]
            let existing = session != nil
            var replay: [(seq: UInt64, text: String)]?
            if var known = session {
                // 一般:依 app 回報的最後序號補送。逼 app 去重時:忽略它,從主機最後收到的 ack 之後全部重送。
                let after = state.behavior.replaysEverythingUnacknowledged ? known.lastAck : request.lastReceivedSeq
                replay = known.sendBuffer.replay(after: after, at: ContinuousClock.now)
                if replay != nil { known.sendBuffer.acknowledge(through: after) }
                session = known
            }
            let canResume = existing && replay != nil
            if !canResume { session = FakeHostSession() }
            state.sessions[request.sessionID] = session
            for item in canResume ? replay ?? [] : [] {
                wire.deliver(.sequencedText(seq: item.seq, text: item.text))
            }
            return (canResume, session?.receive.lastReceived ?? 0)
        }
        return RelayEstablishedLink(wire: wire, channel: PlainFrameChannel(), resumed: resumed, peerLastReceived: peerLast)
    }

    /// 主機主動送一則訊息給 app(進重送緩衝;線斷了就只留在緩衝,等接回補送)。
    func hostPush(_ text: String, session id: String? = nil) {
        state.withLock { state in
            guard let key = id ?? state.sessions.keys.first else { return }
            var session = state.sessions[key] ?? FakeHostSession()
            let seq = session.sendBuffer.push(text, at: ContinuousClock.now)
            state.sessions[key] = session
            state.current?.deliver(.sequencedText(seq: seq, text: text))
        }
    }

    /// 線斷了:主機端不再收也不再送,app 這邊收到 `closed`(中繼服務回收是 1006)。
    /// `silent` 為 true 時之後 app 送的資料靜靜地丟掉(寫進已經死掉的連線);否則寫入會失敗。
    func drop(code: Int? = 1006, silent: Bool = true) {
        let wire = state.withLock { state -> FakeResumeWire? in
            defer { state.current = nil }
            return state.current
        }
        wire?.die(failingSends: !silent)
        wire?.deliver(.closed(code: code))
    }

    /// 中繼的控制通知(例如 `peer down`)。
    func deliverControl(_ text: String) { state.withLock { $0.current }?.deliver(.control(text)) }

    // MARK: - 主機處理 app 送來的框

    private func handle(_ data: Data, from wire: FakeResumeWire, session id: String) {
        guard let frame = wire.decode(data) else { return }
        state.withLock { state in
            guard var session = state.sessions[id] else { return }
            switch frame {
            case .sequencedText(let seq, let text):
                session.arrivals.append(seq)
                switch session.receive.arrive(seq) {
                case .deliver: session.delivered.append(text)
                case .duplicate: session.duplicatesSeen += 1
                case .gap: session.gapsSeen += 1
                }
                if session.receive.ackDue(at: ContinuousClock.now) {
                    session.receive.acknowledged(at: ContinuousClock.now)
                    wire.deliver(.ack(session.receive.lastReceived))
                }
            case .ack(let through):
                session.sendBuffer.acknowledge(through: through)
                session.lastAck = through
            case .ping:
                wire.deliver(.pong)
            default:
                break
            }
            state.sessions[id] = session
        }
    }
}

/// app 與假主機之間的一條線:app 送的框交給主機處理,主機送的框排進 app 的收件匣。
final class FakeResumeWire: RelayWireSession, Sendable {
    private struct State {
        var dead = false
        var failingSends = false
        var closedByApp = false
        var pings = 0
        /// 半開連線:ping 送得出去,但 pong 永遠不回(`sendPing` 一直等到被取消)。
        var stallsPings = false
        var codec = RelayFrameCodec()
    }

    final class Inbox: @unchecked Sendable {
        private var iterator: AsyncStream<RelayWireMessage>.AsyncIterator
        init(_ stream: AsyncStream<RelayWireMessage>) { iterator = stream.makeAsyncIterator() }
        func next() async -> RelayWireMessage? { await iterator.next() }
    }

    private let state = Mutex(State())
    private let inbox: Inbox
    private let continuation: AsyncStream<RelayWireMessage>.Continuation
    private let onAppFrame: @Sendable (FakeResumeWire, Data) -> Void

    init(onAppFrame: @escaping @Sendable (FakeResumeWire, Data) -> Void) {
        let (stream, continuation) = AsyncStream<RelayWireMessage>.makeStream()
        inbox = Inbox(stream)
        self.continuation = continuation
        self.onAppFrame = onAppFrame
    }

    var closedByApp: Bool { state.withLock { $0.closedByApp } }
    var pings: Int { state.withLock { $0.pings } }

    func decode(_ data: Data) -> RelayFrame? {
        state.withLock { try? $0.codec.decode(data) }
    }

    func die(failingSends: Bool) {
        state.withLock {
            $0.dead = true
            $0.failingSends = failingSends
        }
    }

    /// 主機送一個框給 app(線已經死了就送不到)。
    func deliver(_ frame: RelayFrame) {
        guard !state.withLock({ $0.dead }) else { return }
        for plaintext in (try? RelayFrameCodec.encode(frame)) ?? [] { continuation.yield(.binary(plaintext)) }
    }

    /// 中繼服務自己的通知或關閉(線死了也送得到:那就是 app 發現線斷了的方式)。
    func deliver(_ message: RelayWireMessage) { continuation.yield(message) }

    func send(_ data: Data) async throws {
        let (dead, failing, closed) = state.withLock { ($0.dead, $0.failingSends, $0.closedByApp) }
        if closed || (dead && failing) { throw HostServiceError.connectionLost }
        if dead { return }
        onAppFrame(self, data)
    }

    func receive() async throws -> RelayWireMessage {
        guard let message = await inbox.next() else { throw HostServiceError.connectionLost }
        return message
    }

    func sendPing() async throws {
        let (failing, stalls) = state.withLock { state -> (Bool, Bool) in
            state.pings += 1
            return (state.dead && state.failingSends, state.stallsPings)
        }
        if failing { throw HostServiceError.connectionLost }
        // 沒有 pong:等到呼叫端的期限取消它(契約:收到 pong 才返回)。
        if stalls { try await suspendUntilCancelled() }
    }

    /// 之後的 ping 都收不到 pong(半開連線)。
    func stallPings() { state.withLock { $0.stallsPings = true } }

    func close() async {
        let first = state.withLock { state -> Bool in
            defer { state.closedByApp = true }
            return !state.closedByApp
        }
        guard first else { return }
        continuation.yield(.closed(code: 1000))
        continuation.finish()
    }
}
