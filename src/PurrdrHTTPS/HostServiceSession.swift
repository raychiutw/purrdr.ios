import Foundation
import PurrdrCore
import Synchronization

/// 一條到主機服務的 WSS 連線：送出的請求帶請求識別碼，回應依識別碼交回呼叫端(可同時有多個請求);
/// 帶串流識別碼的推送都經同一張登記表(`streams`):事件與 Pane 終端機依序交給呼叫端的串流，
/// 對話紀錄的推送暫存到 `takeBufferedMessages` 取走。
///
/// 串流識別碼：app 指定的(事件、對話紀錄)由 `makeStreamID` 配發 `s<n>`;Pane 終端機是開啟請求的請求識別碼 `r<n>`。
///
/// 連線結束(斷線、close frame、權杖被拒、心跳逾時)後不再使用;所有等待中的請求與串流以結束原因失敗，不重送。
actor HostServiceSession {
    /// 這條連線用的裝置權杖(被拒時記下是哪一個)。
    let deviceToken: String
    private let socket: any WebSocketSession
    private var pending: [String: CheckedContinuation<HostServiceProtocol.ServerMessage, any Error>] = [:]
    /// 診斷(#1211,只有中繼連線開):等待中的請求種類(固定的協定訊息案例名)、連線建立與最近收到資料的時間。
    private var tracksRequests = false
    private var pendingKinds: [String: (number: Int, kind: String)] = [:]
    private let openedAt = ContinuousClock.now
    private var lastInboundAt: ContinuousClock.Instant?
    /// 等待回應的開串流請求被放棄時要送的關閉訊息(請求識別碼 → 訊息):請求可能已到主機、主機已開了串流。
    private var closingOnAbandon: [String: String] = [:]
    /// 等待回應中、帶送出識別碼的請求收到 `request.accepted`(主機已收下,#892)時要通知誰(請求識別碼 → 通知)。
    private var acceptanceObservers: [String: @Sendable () -> Void] = [:]
    private var closeWaiters: [UUID: CheckedContinuation<any Error, Never>] = [:]
    /// 開著的串流(串流識別碼 → 收訊息的方式)。
    private var streams: [String: OpenStream] = [:]
    private var ending: (any Error)?
    /// 收 `queue.changed` 推送的觀察者(Send When Done,#305);推送不屬於任何串流，每個觀察者都收到。
    private var queueObservers: [UUID: AsyncThrowingStream<HostServiceProtocol.QueueChanged, any Error>.Continuation] = [:]
    /// 回應是一串訊息的請求(Pane 終端機重播的分塊與結束標記,#902):請求識別碼 → 依序收訊息的方式。
    private var replies: [String: Messages.Continuation] = [:]
    /// 登入 Shell 的推送(`shell.output` 等,以 `shell_id` 識別、不屬於任何串流):每個觀察者都收到,自己依 `shell_id` 篩(purrdr.host#208)。
    private var shellObservers: [UUID: Messages.Continuation] = [:]
    private var nextRequestNumber = 0
    private var nextStreamNumber = 0
    /// 對端以關閉碼 4000 結束(被同一支裝置的另一條連線取代,#1211);在通知結束原因之前設好。
    private let replaced = Mutex(false)
    nonisolated var wasReplaced: Bool { replaced.withLock { $0 } }
    private var reader: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    /// 待送的訊息(請求與串流上的輸入),由同一個寫入者依呼叫順序送出(例如關掉串流不會比開串流先到主機)。
    private let outgoing: AsyncStream<Outgoing>
    private let outgoingQueue: AsyncStream<Outgoing>.Continuation
    private var beating: Task<Void, Never>?
    private var heartbeat: HostServiceHeartbeat
    /// 心跳之間的等待;換心跳節奏時叫醒(立刻 ping 一次，之後照新間隔)。
    private let heartbeatSignal: WakeSignal
    private let sleep: Sleep
    /// 連線結束的原因(診斷,#689)與觀察者;只通知一次。
    private var endReason: HTTPSDropReason?
    private var endObserver: (@Sendable (HTTPSDropReason) -> Void)?

    private struct Outgoing: Sendable {
        var text: String
        /// 只有要分清「有沒有寫出」的請求帶著。
        var mark: RequestWriteMark?
    }

    typealias Messages = AsyncThrowingStream<HostServiceProtocol.ServerMessage, any Error>

    /// 推送訊息怎麼交給呼叫端。
    private enum OpenStream {
        /// 依序交給串流;主機端結束串流或連線結束時結束。
        case delivering(Messages.Continuation)
        /// 暫存，呼叫端取走;積壓太多時丟掉整個串流。
        case buffering([HostServiceProtocol.ServerMessage])
    }

    /// - Parameters:
    ///   - heartbeat: 心跳的間隔與逾時;送出卡住超過逾時也當作斷線。
    ///   - sleep: 心跳與送出的計時(測試注入)。
    init(socket: any WebSocketSession, deviceToken: String, heartbeat: HostServiceHeartbeat, sleep: @escaping Sleep) {
        self.socket = socket
        self.deviceToken = deviceToken
        self.heartbeat = heartbeat
        self.sleep = sleep
        heartbeatSignal = WakeSignal(sleep: sleep)
        (outgoing, outgoingQueue) = AsyncStream<Outgoing>.makeStream()
    }

    var isOpen: Bool { ending == nil }

    func start() {
        reader = Task { await self.readUntilClosed() }
        writer = Task { await self.writeInOrder() }
        beating = Task { await self.beat() }
    }

    /// 配發 app 指定的串流識別碼(這條連線內不重複)。
    func makeStreamID() -> String {
        nextStreamNumber += 1
        return "s\(nextStreamNumber)"
    }

    /// 開始依序收這個串流的推送(在送出開始串流的請求之前呼叫，才不會漏掉緊接著回應的推送)。
    /// 主機端結束串流時先交出那則訊息再結束;連線結束時以結束原因失敗。
    func openStream(_ streamID: String) -> Messages {
        let (messages, continuation) = Messages.makeStream()
        if let ending {
            continuation.finish(throwing: ending)
        } else {
            streams[streamID] = .delivering(continuation)
        }
        return messages
    }

    /// 開始暫存這個串流的推送，之後以 `takeBufferedMessages` 取走。
    func openBufferedStream(_ streamID: String) {
        streams[streamID] = .buffering([])
    }

    /// 取走這個串流目前暫存的推送;串流沒開、已關或積壓太多被丟掉時是 `nil`。
    func takeBufferedMessages(_ streamID: String) -> [HostServiceProtocol.ServerMessage]? {
        guard case .buffering(let messages) = streams[streamID] else { return nil }
        streams[streamID] = .buffering([])
        return messages
    }

    /// 不再收這個串流;回傳它原本是否還開著(主機端已結束或連線已斷的回 `false`)。
    @discardableResult
    func closeStream(_ streamID: String) -> Bool {
        guard let stream = streams.removeValue(forKey: streamID) else { return false }
        if case .delivering(let continuation) = stream { continuation.finish() }
        return true
    }

    /// 送出一個請求(`make` 拿到請求識別碼),等同一個識別碼的回應。外層取消時丟 `CancellationError`。
    /// 帶送出識別碼的請求(`agent.prompt`、`agent.start`,#892)主機先回 `request.accepted`:那不是結果,只通知 `onAccepted`,繼續等結果。
    func request(
        _ make: @Sendable (String) -> HostServiceProtocol.ClientMessage, onAccepted: (@Sendable () -> Void)? = nil
    ) async throws -> HostServiceProtocol.ServerMessage {
        try await request(make, stream: nil, closing: nil, onAccepted: onAccepted).reply
    }

    func request(
        _ make: @Sendable (String) -> HostServiceProtocol.ClientMessage, mark: RequestWriteMark
    ) async throws -> HostServiceProtocol.ServerMessage {
        try await request(make, stream: nil, closing: nil, mark: mark).reply
    }

    /// 送出開啟串流的請求，串流識別碼是這個請求識別碼(Pane 終端機)。回應之後帶這個串流識別碼的訊息依序交給
    /// `messages`;主機端結束串流或連線結束時 `messages` 結束。開啟失敗時 `messages` 不會有訊息。
    /// 送出後被取消時以 `close` 請主機關掉串流(主機可能已開了)。
    func requestStream(
        _ make: @Sendable (String) -> HostServiceProtocol.ClientMessage,
        closing close: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> StreamReply {
        let (messages, continuation) = Messages.makeStream()
        let (requestID, reply) = try await request(make, stream: continuation, closing: close)
        if case .errorMessage = reply {
            closeStream(requestID)
        } else if Task.isCancelled {
            // 回應與取消同時到：主機已開了串流，呼叫端卻不會用。
            closeStream(requestID)
            outgoingQueue.yield(Outgoing(text: try Self.encode(close(requestID))))
            throw CancellationError()
        }
        return StreamReply(reply: reply, messages: messages)
    }

    /// `requestStream` 的回應與之後的串流訊息。
    struct StreamReply {
        var reply: HostServiceProtocol.ServerMessage
        var messages: Messages
    }

    /// 送出回應是一串訊息的請求(`pane.terminal.replay`):同一個請求識別碼的訊息依序交給 `messages`,
    /// 結束標記(`isFinalReply`)或錯誤訊息之後結束;連線結束時以結束原因失敗。呼叫端不再讀就不再收。
    func requestReplies(_ make: @Sendable (String) -> HostServiceProtocol.ClientMessage) throws -> Messages {
        if let ending { throw ending }
        nextRequestNumber += 1
        let requestID = "r\(nextRequestNumber)"
        let text = try Self.encode(make(requestID))
        let (messages, continuation) = Messages.makeStream()
        replies[requestID] = continuation
        continuation.onTermination = { _ in Task { await self.stopReplies(requestID) } }
        outgoingQueue.yield(Outgoing(text: text))
        return messages
    }

    private func stopReplies(_ requestID: String) {
        replies[requestID] = nil
    }

    /// 開始收登入 Shell 的推送(在送出 `shell.open`／`shell.attach` 之前呼叫,才不會漏掉緊接著到的輸出);連線結束時以結束原因失敗。
    func observeShells() -> (id: UUID, messages: Messages) {
        let (messages, continuation) = Messages.makeStream()
        let id = UUID()
        if let ending {
            continuation.finish(throwing: ending)
        } else {
            shellObservers[id] = continuation
        }
        continuation.onTermination = { _ in Task { await self.stopObservingShells(id) } }
        return (id, messages)
    }

    func stopObservingShells(_ id: UUID) {
        shellObservers.removeValue(forKey: id)?.finish()
    }

    /// 開始收 `queue.changed` 推送;連線結束時以結束原因結束。呼叫端先開再讀佇列，才不會漏掉中間的變動。
    func observeQueueChanges() -> AsyncThrowingStream<HostServiceProtocol.QueueChanged, any Error> {
        let (changes, continuation) = AsyncThrowingStream<HostServiceProtocol.QueueChanged, any Error>.makeStream()
        if let ending {
            continuation.finish(throwing: ending)
            return changes
        }
        let id = UUID()
        queueObservers[id] = continuation
        continuation.onTermination = { _ in Task { await self.stopObservingQueue(id) } }
        return changes
    }

    private func stopObservingQueue(_ id: UUID) {
        queueObservers[id] = nil
    }

    /// 送出沒有回應的訊息(串流上的輸入),與請求排在同一個佇列。連線已結束時丟結束原因;送出失敗時連線結束。
    func post(_ message: HostServiceProtocol.ClientMessage) throws {
        if let ending { throw ending }
        outgoingQueue.yield(Outgoing(text: try Self.encode(message)))
    }

    /// 串流先登記再送出請求：回應之後立刻到的串流訊息不會漏掉。
    private func request(
        _ make: @Sendable (String) -> HostServiceProtocol.ClientMessage,
        stream: Messages.Continuation?,
        closing close: (@Sendable (String) -> HostServiceProtocol.ClientMessage)?,
        onAccepted: (@Sendable () -> Void)? = nil,
        mark: RequestWriteMark? = nil
    ) async throws -> (requestID: String, reply: HostServiceProtocol.ServerMessage) {
        if let ending {
            stream?.finish(throwing: ending)
            throw ending
        }
        nextRequestNumber += 1
        let requestID = "r\(nextRequestNumber)"
        let message = make(requestID)
        let text = try Self.encode(message)
        if tracksRequests {
            if pendingKinds.count > 64 { pendingKinds = pendingKinds.filter { pending[$0.key] != nil } }
            pendingKinds[requestID] = (nextRequestNumber, Self.kind(of: message))
        }
        let closing = try close.map { try Self.encode($0(requestID)) }
        if let stream { streams[requestID] = .delivering(stream) }
        let reply: HostServiceProtocol.ServerMessage = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(throwing: CancellationError()) }
                pending[requestID] = continuation
                closingOnAbandon[requestID] = closing
                acceptanceObservers[requestID] = onAccepted
                outgoingQueue.yield(Outgoing(text: text, mark: mark))
            }
        } onCancel: {
            Task { await self.abandon(requestID) }
        }
        return (requestID, reply)
    }

    private static func encode(_ message: HostServiceProtocol.ClientMessage) throws -> String {
        try String(decoding: JSONEncoder().encode(message), as: UTF8.self)
    }

    /// 等到連線結束，回傳結束原因。外層取消時回 `CancellationError`。
    func waitUntilClosed() async -> any Error {
        if let ending { return ending }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let ending { return continuation.resume(returning: ending) }
                guard !Task.isCancelled else { return continuation.resume(returning: CancellationError()) }
                closeWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task { await self.stopWaiting(waiterID) }
        }
    }

    /// 開始記錄等待中的請求與最近收到資料的時間(診斷用,不改任何行為)。
    func enableRequestDiagnostics() { tracksRequests = true }

    /// 請求逾時時的診斷快照:最早送出、還在等的請求種類、距上次收到資料與距連線建立的毫秒、等待中的請求數。
    func timeoutSnapshot() -> (kind: String?, sinceInboundMs: Int?, sinceOpenMs: Int, pending: Int) {
        let now = ContinuousClock.now
        func milliseconds(_ duration: Duration) -> Int {
            Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
        }
        let oldest = pendingKinds.filter { pending[$0.key] != nil }.values.min { $0.number < $1.number }
        return (oldest?.kind, lastInboundAt.map { milliseconds(now - $0) }, milliseconds(now - openedAt), pending.count)
    }

    /// 協定訊息的種類代碼:列舉案例名(固定、不含內容)。
    private static func kind(of message: HostServiceProtocol.ClientMessage) -> String {
        Mirror(reflecting: message).children.first?.label ?? "unknown"
    }

    /// 連線結束時通知一次(握手完成後才接上;已經結束就立刻通知)。
    func observeEnd(_ observer: @escaping @Sendable (HTTPSDropReason) -> Void) {
        if let endReason { return observer(endReason) }
        endObserver = observer
    }

    func close() async {
        end(with: HostServiceError.connectionLost, reason: .disconnectRequested)
        await socket.close()
    }

    static let replacedCloseCode = 4000

    /// 一個暫存串流最多積壓的推送數;超過就丟掉整個串流(呼叫端重新開始)。
    static let maximumPendingStreamMessages = 256

    // MARK: - 內部

    /// 換心跳的間隔與逾時(快速偵測斷線時較短):立刻 ping 一次，之後照新的間隔。
    func setHeartbeat(_ heartbeat: HostServiceHeartbeat) {
        guard heartbeat != self.heartbeat else { return }
        self.heartbeat = heartbeat
        heartbeatSignal.wake()
    }

    /// 每 `interval` 送一次 ping;`timeout` 內沒有 pong 就當作斷線(網路換了路徑、主機睡著)。
    private func beat() async {
        while ending == nil {
            do {
                try await heartbeatSignal.wait(atMost: heartbeat.interval)
            } catch {
                return
            }
            guard ending == nil else { return }
            let pong = await Self.outcome(of: { [socket] in try await socket.sendPing() }, within: heartbeat.timeout, sleep: sleep)
            guard case .success = pong else {
                end(with: HostServiceError.connectionLost, reason: .heartbeatTimeout)
                await socket.close()
                return
            }
        }
    }

    /// `work` 與計時賽跑，逾時回 `nil`;不等輸的一方結束(卡住的收送在連線關閉時才返回)。
    private static func outcome(
        of work: @escaping @Sendable () async throws -> Void, within timeout: Duration, sleep: @escaping Sleep
    ) async -> Result<Void, any Error>? {
        let (outcomes, continuation) = AsyncStream<Result<Void, any Error>?>.makeStream()
        let working = Task {
            do {
                try await work()
                continuation.yield(.success(()))
            } catch {
                continuation.yield(.failure(error))
            }
        }
        let timer = Task {
            try? await sleep(timeout)
            continuation.yield(nil)
        }
        var iterator = outcomes.makeAsyncIterator()
        let first = await iterator.next() ?? nil
        working.cancel()
        timer.cancel()
        continuation.finish()
        return first
    }

    /// 送出卡住超過心跳逾時就當作斷線：等待中的請求以 `connectionLost` 結束，不必等到各自的期限。
    private func writeInOrder() async {
        for await next in outgoing {
            // 交給傳輸層就算寫出(位元組可能已經出去);呼叫端已放棄的不再寫。
            if let mark = next.mark, !mark.claim() { continue }
            let text = next.text
            switch await Self.outcome(of: { [socket] in try await socket.send(text) }, within: heartbeat.timeout, sleep: sleep) {
            case .success:
                continue
            case .failure(let error):
                // 主機關閉前送的原因(例如權杖被拒)可能還沒讀到：讀取端先結束就以它的原因為準。
                await waitForReader(within: Self.sendFailureGrace)
                end(with: error as? HostServiceError ?? .connectionLost, reason: Self.reason(for: error))
                return
            case nil:
                end(with: HostServiceError.connectionLost, reason: .heartbeatTimeout)
                await socket.close()
                return
            }
        }
    }

    /// 送出失敗後等讀取端讀完已到的訊息的上限。
    static let sendFailureGrace: Duration = .seconds(1)

    /// 等讀取端結束(連線結束)或 `limit` 到，先到的為準。
    private func waitForReader(within limit: Duration) async {
        let (outcomes, continuation) = AsyncStream<Void>.makeStream()
        let readerEnded = Task { [reader] in
            await reader?.value
            continuation.yield()
        }
        let timer = Task { [sleep] in
            try? await sleep(limit)
            continuation.yield()
        }
        var iterator = outcomes.makeAsyncIterator()
        _ = await iterator.next()
        readerEnded.cancel()
        timer.cancel()
        continuation.finish()
    }

    /// 請求被取消：還沒有回應時，開串流的請求另送關閉訊息。
    private func abandon(_ requestID: String) {
        let closing = closingOnAbandon.removeValue(forKey: requestID)
        acceptanceObservers[requestID] = nil
        closeStream(requestID)
        guard let continuation = pending.removeValue(forKey: requestID) else { return }
        continuation.resume(throwing: CancellationError())
        if let closing { outgoingQueue.yield(Outgoing(text: closing)) }
    }

    private func stopWaiting(_ waiterID: UUID) {
        closeWaiters.removeValue(forKey: waiterID)?.resume(returning: CancellationError())
    }

    private func readUntilClosed() async {
        while ending == nil {
            let message: WebSocketMessage
            do {
                message = try await socket.receive()
            } catch {
                end(with: error as? HostServiceError ?? .connectionLost, reason: Self.reason(for: error))
                break
            }
            switch message {
            case .closed(let code):
                if code == Self.replacedCloseCode { replaced.withLock { $0 = true } }
                let unauthorized = code == Self.unauthorizedCloseCode
                end(
                    with: unauthorized ? HostServiceError.deviceTokenInvalid : HostServiceError.connectionLost,
                    reason: unauthorized ? .tokenRejected : .closedByPeer)
            case .text(let text):
                if tracksRequests { lastInboundAt = ContinuousClock.now }
                deliver(text)
            }
        }
        await socket.close()
    }

    /// 0.15.0 之前的主機服務,`agent.start.result` 沒有 `launch_pending`(schema 現在必填):補成 `false`(一律當就緒,與 0.14 以前的行為一致)。只在一般解碼失敗後才呼叫。
    private static func withLaunchPending(_ data: Data) -> Data {
        guard data.range(of: Data("agent.start.result".utf8)) != nil,
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["type"] as? String == "agent.start.result", object["launch_pending"] == nil
        else { return data }
        object["launch_pending"] = false
        return (try? JSONSerialization.data(withJSONObject: object)) ?? data
    }

    private func deliver(_ text: String) {
        var data = Data(text.utf8)
        var decoded = try? JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: data)
        if decoded == nil {
            // 只有讀不懂的 frame 才進這裡(正常的 frame、對話紀錄與終端機串流不掃描、不重編碼):舊版主機服務的 `agent.start.result` 補欄位後再讀一次。
            let patched = Self.withLaunchPending(data)
            if let message = try? JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: patched) { decoded = message; data = patched }
        }
        guard let message = decoded else {
            // 讀不懂的回應：有請求識別碼就讓那個請求失敗，其他略過(之後版本的訊息)。
            if let requestID = (try? JSONDecoder().decode(RequestIDOnly.self, from: data))?.requestId {
                pending.removeValue(forKey: requestID)?.resume(throwing: HostServiceError.unexpectedResponse)
            }
            return
        }
        if let streamID = message.streamID { return push(message, to: streamID) }
        if let requestID = message.requestID, let continuation = replies[requestID] {
            continuation.yield(message)
            if message.isFinalReply {
                replies[requestID] = nil
                continuation.finish()
            }
            return
        }
        switch message {
        case .queueChanged(let change):
            for continuation in queueObservers.values { continuation.yield(change) }
        case .shellOutput, .shellDetached, .shellClosed, .shellInputModes:
            for continuation in shellObservers.values { continuation.yield(message) }
        case .requestAccepted(let accepted):
            // 主機已收下(#892):結果之後以同一個請求識別碼另外回,請求繼續等。
            if pending[accepted.requestId] != nil { acceptanceObservers[accepted.requestId]?() }
        case .errorMessage(let error) where error.requestId == nil:
            // 權杖無效或已撤銷：主機服務接著會以 4401 關閉。
            if let rejection = HostServiceError(tokenRejection: error.code) { end(with: rejection, reason: .tokenRejected) }
        default:
            if let requestID = message.requestID {
                closingOnAbandon[requestID] = nil
                acceptanceObservers[requestID] = nil
                pending.removeValue(forKey: requestID)?.resume(returning: message)
            }
        }
    }

    private func push(_ message: HostServiceProtocol.ServerMessage, to streamID: String) {
        switch streams[streamID] {
        case .delivering(let continuation):
            continuation.yield(message)
            if message.endsStream { closeStream(streamID) }
        case .buffering(var messages):
            messages.append(message)
            streams[streamID] = messages.count > Self.maximumPendingStreamMessages ? nil : .buffering(messages)
        case nil:
            break
        }
    }

    /// 連線結束：等待中的請求、串流與等待者都以 `error` 結束。
    private func end(with error: any Error, reason: HTTPSDropReason) {
        guard ending == nil else { return }
        ending = error
        endReason = reason
        let observer = endObserver
        endObserver = nil
        observer?(reason)
        beating?.cancel()
        writer?.cancel()
        outgoingQueue.finish()
        let requests = pending
        pending = [:]
        closingOnAbandon = [:]
        acceptanceObservers = [:]
        for continuation in requests.values { continuation.resume(throwing: error) }
        let openStreams = streams
        streams = [:]
        for case .delivering(let continuation) in openStreams.values { continuation.finish(throwing: error) }
        let repliers = replies
        replies = [:]
        for continuation in repliers.values { continuation.finish(throwing: error) }
        let shells = shellObservers
        shellObservers = [:]
        for continuation in shells.values { continuation.finish(throwing: error) }
        let observers = queueObservers
        queueObservers = [:]
        for continuation in observers.values { continuation.finish(throwing: error) }
        let waiters = closeWaiters
        closeWaiters = [:]
        for continuation in waiters.values { continuation.resume(returning: error) }
    }

    /// 錯誤換成診斷原因:權杖被拒就是 `tokenRejected`,主機服務的其他錯誤視為對端關閉,其餘是網路錯誤(描述只給開發者看)。
    private static func reason(for error: any Error) -> HTTPSDropReason {
        if let rejected = error as? HostServiceError {
            return rejected.requiresPairing ? .tokenRejected : .closedByPeer
        }
        return .networkError("\(error)")
    }

    /// 權杖無效或已撤銷時主機服務關閉連線的 close code。
    static let unauthorizedCloseCode = 4401

    private struct RequestIDOnly: Decodable {
        var requestId: String?

        enum CodingKeys: String, CodingKey {
            case requestId = "request_id"
        }
    }
}

extension HostServiceProtocol.ServerMessage {
    /// 串流上的推送帶的串流識別碼(回應是 `nil`)。
    var streamID: String? {
        switch self {
        case .subscribedEvent(let message): message.streamId
        case .eventsEnded(let message): message.streamId
        case .transcriptUpdate(let message): message.streamId
        case .conversationUpdate(let message): message.streamId
        case .paneTerminalFrame(let message): message.streamId
        case .paneTerminalClosed(let message): message.streamId
        case .agentRequestOpened(let message): message.streamId
        case .agentRequestClosed(let message): message.streamId
        // 裝置核准的推送屬於 `device_approvals.subscribe` 的串流(0.58.0 協定;由 `HTTPSDeviceApprovals` 訂閱,沒有對應串流就略過)。
        case .deviceApprovalOpened(let message): message.streamId
        case .deviceApprovalClosed(let message): message.streamId
        // 0.58.0 協定的 Codex 即時推送(`conversation.open` 帶 `live` 才會有;app 還沒要求,沒有對應串流就略過)。
        case .conversationLive(let message): message.streamId
        // relay 尚未啟用,#979 之後才用:同步 purrdr.host fefbe959 連帶進來的 relay.* 型別,這裡只維持 switch 完整(回應、沒有串流),不開啟任何行為。
        case .relayStatusResult, .relayInstallResult, .relayRemoveResult, .relayAccessResult,
            .antigravityHooksStatusResult, .antigravityHooksInstallResult, .antigravityHooksRemoveResult,
            .welcome, .agentsListResult, .paneSendKeysResult, .transcriptLocateResult, .transcriptWindowResult, .transcriptFollowResult,
            .transcriptWorkflowRunResult,
            .conversationOpenResult, .conversationOlderResult, .conversationCloseResult, .conversationPreviewsResult, .conversationSubagentResult, .conversationAwayResult,
             .transcriptUnfollowResult, .paneSendTextResult, .agentPromptResult, .eventsSubscribeResult, .eventsUnsubscribeResult,
             .paneTerminalOpenResult, .fileStatResult, .fileReadResult, .errorMessage,
             .transcriptPreviewsResult,
             .transcriptSubagentResult,
             .transcriptWorkflowResult,
             .transcriptDelegationResult,
             .directoryListResult, .slashListResult, .usageCodexResult, .usageClaudeResult, .usageSessionContextResult,
             .claudeUsageStatusResult, .claudeUsageInstallResult, .claudeUsageRemoveResult,
             .pushStatusResult,
             .pushInstallResult,
             .pushRemoveResult,
             .pushUpdateMutedResult,
             .pushTestResult,
             .workspaceCreateResult,
             .workspaceRenameResult,
             .tabRenameResult,
             .tabCreateResult,
             .tabCloseResult,
             .workspaceCloseResult,
             .worktreeCreateResult,
             .agentStartResult,
             .fileUploadStartResult, .folderUploadStartResult, .folderUploadChunkResult, .paneReportPresenceResult,
             .fileUploadChunkResult,
             .devicesListResult,
             .devicesRevokeResult, .deviceRevokeSelfResult,
             .hostServiceStatusResult,
             .hostServiceUpdateResult,
             .hostServiceSetAutoUpdateResult, .hostServiceSetChannelResult,
             .paneReadResult,
             .sessionsListResult,
             .gitStatusResult,
             .gitDiffResult,
             .queueListResult,
             .queueAddResult,
             .queueRemoveResult,
             .queueReorderResult,
             .herdrSetupResult, .herdrSetupStatusResult, .adeStatusResult,
             .usageAntigravityResult, .antigravityUsageStatusResult, .antigravityUsageInstallResult, .antigravityUsageRemoveResult,
             .claudeHooksStatusResult, .claudeHooksInstallResult, .claudeHooksRemoveResult,
             .codexPaneTitleStatusResult, .codexPaneTitleInstallResult, .codexPaneTitleRestoreResult,
             .agentRequestsSubscribeResult, .agentRequestsUnsubscribeResult, .permissionAnswerResult,
             .questionAnswerResult, .herdrThemeReadResult,
             .youShouldKnowReadResult, .youShouldKnowAddKnownResult, .youShouldKnowRemoveKnownResult, .youShouldKnowKnewItResult,
             .youShouldKnowRestoreResult, .youShouldKnowDismissResult, .youShouldKnowLearnMoreResult,
             .agentActivationStatusResult, .agentActivationEnableResult, .agentActivationDisableResult, .agentActivationRegisterResult,
             .agentIntegrationStatusResult, .agentIntegrationInstallResult, .agentIntegrationRestoreResult, .agentsInstalledResult, .modelCatalogReadResult,
             .themeReferenceStatusResult, .themeReferenceInstallResult, .themeReferenceRemoveResult,
             .codexLauncherStatusResult, .codexLauncherInstallResult, .codexLauncherRemoveResult, .authorizedKeyRestoreResult,
             .requestAccepted, .agentControlsResult, .agentControlsSwitchResult, .agentStopResult,
             // pane.screen_state 的回應:由請求端依 request_id 收,不當串流事件。
             .paneScreenStateResult,
             .agentLaunchOptionsResult,
             .agentBackgroundResult, .agentSourceProjectsResult, .agentSourceCreateOptionsResult, .agentSourceAddProjectResult, .agentSourceCreateResult,
             // app 還沒送出對應的請求(取代資料夾、更新 herdr)。
             .folderReplaceStartResult, .folderReplaceFinishResult, .herdrUpdateCheckResult, .herdrUpdateResult, .herdrUpdateStatusResult,
             // 0.58.0 協定新增、app 還沒送出對應請求的回應(各自的票再接上)。
             .conversationToolOutputResult, .paneTerminalReplayChunk, .paneTerminalReplayEnd,
             .shellOpenResult, .shellAttachResult, .shellCloseResult, .shellListResult,
             .deviceApprovalsSubscribeResult, .deviceApprovalAnswerResult,
             // 主機檔案管理(files.*)的回應:沒有串流。
             .filesRootsResult, .filesListResult, .filesDownloadResult, .filesDeleteResult, .filesRenameResult, .filesMkdirResult,
             .filesMoveResult, .filesCopyResult, .filesTextReadResult, .filesTextWriteResult,
             // 登入 Shell 的推送以 `shell_id` 識別,不是串流:app 還沒開 shell,略過。
             .shellOutput, .shellDetached, .shellClosed, .shellInputModes,
             // 不屬於任何串流的推送：`deliver` 交給 `queue.changed` 的觀察者(Send When Done,#305)。
             .queueChanged: nil
        }
    }

    /// 一串回應(`requestReplies`)的最後一則:結束標記,或這個請求的錯誤。
    var isFinalReply: Bool {
        switch self {
        case .paneTerminalReplayEnd, .errorMessage: true
        default: false
        }
    }

    /// 主機端結束串流的訊息(交出這則後串流結束)。
    var endsStream: Bool {
        switch self {
        case .eventsEnded, .paneTerminalClosed: true
        default: false
        }
    }

    /// 回應帶回的請求識別碼(沒有對應請求的錯誤是 `nil`)。
    var requestID: String? {
        switch self {
        case .welcome(let message): message.requestId
        case .agentsListResult(let message): message.requestId
        case .paneSendKeysResult(let message): message.requestId
        case .transcriptLocateResult(let message): message.requestId
        case .transcriptWindowResult(let message): message.requestId
        case .transcriptFollowResult(let message): message.requestId
        case .transcriptWorkflowRunResult(let message): message.requestId
        case .conversationOpenResult(let message): message.requestId
        case .conversationOlderResult(let message): message.requestId
        case .conversationCloseResult(let message): message.requestId
        case .conversationPreviewsResult(let message): message.requestId
        case .conversationSubagentResult(let message): message.requestId
        case .conversationAwayResult(let message): message.requestId
        case .transcriptUnfollowResult(let message): message.requestId
        case .paneSendTextResult(let message): message.requestId
        case .agentPromptResult(let message): message.requestId
        case .eventsSubscribeResult(let message): message.requestId
        case .eventsUnsubscribeResult(let message): message.requestId
        case .paneTerminalOpenResult(let message): message.requestId
        case .fileStatResult(let message): message.requestId
        case .fileReadResult(let message): message.requestId
        case .pushStatusResult(let message): message.requestId
        case .pushInstallResult(let message): message.requestId
        case .pushRemoveResult(let message): message.requestId
        case .pushUpdateMutedResult(let message): message.requestId
        case .pushTestResult(let message): message.requestId
        case .errorMessage(let message): message.requestId
        case .transcriptPreviewsResult(let message): message.requestId
        case .transcriptSubagentResult(let message): message.requestId
        case .transcriptWorkflowResult(let message): message.requestId
        case .transcriptDelegationResult(let message): message.requestId
        case .workspaceCreateResult(let message): message.requestId
        case .workspaceRenameResult(let message): message.requestId
        case .tabRenameResult(let message): message.requestId
        case .tabCreateResult(let message): message.requestId
        case .tabCloseResult(let message): message.requestId
        case .workspaceCloseResult(let message): message.requestId
        case .worktreeCreateResult(let message): message.requestId
        case .agentStartResult(let message): message.requestId
        case .fileUploadStartResult(let message): message.requestId
        case .fileUploadChunkResult(let message): message.requestId
        case .folderUploadStartResult(let message): message.requestId
        case .folderUploadChunkResult(let message): message.requestId
        case .paneReportPresenceResult(let message): message.requestId
        case .devicesListResult(let message): message.requestId
        case .devicesRevokeResult(let message): message.requestId
        case .deviceRevokeSelfResult(let message): message.requestId
        case .hostServiceStatusResult(let message): message.requestId
        case .hostServiceUpdateResult(let message): message.requestId
        case .hostServiceSetAutoUpdateResult(let message): message.requestId
        case .hostServiceSetChannelResult(let message): message.requestId
        case .paneReadResult(let message): message.requestId
        case .sessionsListResult(let message): message.requestId
        case .gitStatusResult(let message): message.requestId
        case .gitDiffResult(let message): message.requestId
        case .queueListResult(let message): message.requestId
        case .queueAddResult(let message): message.requestId
        case .queueRemoveResult(let message): message.requestId
        case .queueReorderResult(let message): message.requestId
        case .herdrSetupResult(let message): message.requestId
        case .herdrSetupStatusResult(let message): message.requestId
        case .adeStatusResult(let message): message.requestId
        case .directoryListResult(let message): message.requestId
        case .slashListResult(let message): message.requestId
        case .usageCodexResult(let message): message.requestId
        case .usageClaudeResult(let message): message.requestId
        case .usageSessionContextResult(let message): message.requestId
        case .claudeUsageStatusResult(let message): message.requestId
        case .claudeUsageInstallResult(let message): message.requestId
        case .claudeUsageRemoveResult(let message): message.requestId
        case .usageAntigravityResult(let message): message.requestId
        case .antigravityUsageStatusResult(let message): message.requestId
        case .antigravityUsageInstallResult(let message): message.requestId
        case .antigravityUsageRemoveResult(let message): message.requestId
        case .requestAccepted(let message): message.requestId
        case .agentControlsResult(let message): message.requestId
        case .agentControlsSwitchResult(let message): message.requestId
        case .agentStopResult(let message): message.requestId
        case .paneScreenStateResult(let message): message.requestId
        case .agentLaunchOptionsResult(let message): message.requestId
        case .agentBackgroundResult(let message): message.requestId
        case .agentSourceProjectsResult(let message): message.requestId
        case .agentSourceCreateOptionsResult(let message): message.requestId
        case .agentSourceAddProjectResult(let message): message.requestId
        case .agentSourceCreateResult(let message): message.requestId
        case .folderReplaceStartResult(let message): message.requestId
        case .folderReplaceFinishResult(let message): message.requestId
        case .herdrUpdateCheckResult(let message): message.requestId
        case .herdrUpdateResult(let message): message.requestId
        case .herdrUpdateStatusResult(let message): message.requestId
        case .claudeHooksStatusResult(let message): message.requestId
        case .claudeHooksInstallResult(let message): message.requestId
        case .claudeHooksRemoveResult(let message): message.requestId
        case .codexPaneTitleStatusResult(let message): message.requestId
        case .codexPaneTitleInstallResult(let message): message.requestId
        case .codexPaneTitleRestoreResult(let message): message.requestId
        case .agentRequestsSubscribeResult(let message): message.requestId
        case .agentRequestsUnsubscribeResult(let message): message.requestId
        case .permissionAnswerResult(let message): message.requestId
        case .questionAnswerResult(let message): message.requestId
        case .herdrThemeReadResult(let message): message.requestId
        case .youShouldKnowReadResult(let message): message.requestId
        case .youShouldKnowAddKnownResult(let message): message.requestId
        case .youShouldKnowRemoveKnownResult(let message): message.requestId
        case .youShouldKnowKnewItResult(let message): message.requestId
        case .youShouldKnowRestoreResult(let message): message.requestId
        case .youShouldKnowDismissResult(let message): message.requestId
        case .youShouldKnowLearnMoreResult(let message): message.requestId
        case .agentActivationStatusResult(let message): message.requestId
        case .agentActivationEnableResult(let message): message.requestId
        case .agentActivationDisableResult(let message): message.requestId
        case .agentActivationRegisterResult(let message): message.requestId
        case .agentIntegrationStatusResult(let message): message.requestId
        case .agentIntegrationInstallResult(let message): message.requestId
        case .agentIntegrationRestoreResult(let message): message.requestId
        case .agentsInstalledResult(let message): message.requestId
        case .modelCatalogReadResult(let message): message.requestId
        case .themeReferenceStatusResult(let message): message.requestId
        case .themeReferenceInstallResult(let message): message.requestId
        case .themeReferenceRemoveResult(let message): message.requestId
        case .codexLauncherStatusResult(let message): message.requestId
        case .codexLauncherInstallResult(let message): message.requestId
        case .codexLauncherRemoveResult(let message): message.requestId
        case .authorizedKeyRestoreResult(let message): message.requestId
        case .conversationToolOutputResult(let message): message.requestId
        case .paneTerminalReplayChunk(let message): message.requestId
        case .paneTerminalReplayEnd(let message): message.requestId
        case .shellOpenResult(let message): message.requestId
        case .shellAttachResult(let message): message.requestId
        case .shellCloseResult(let message): message.requestId
        case .shellListResult(let message): message.requestId
        case .deviceApprovalsSubscribeResult(let message): message.requestId
        case .deviceApprovalAnswerResult(let message): message.requestId
        case .filesRootsResult(let message): message.requestId
        case .filesListResult(let message): message.requestId
        case .filesDownloadResult(let message): message.requestId
        case .filesDeleteResult(let message): message.requestId
        case .filesRenameResult(let message): message.requestId
        case .filesMkdirResult(let message): message.requestId
        case .filesMoveResult(let message): message.requestId
        case .filesCopyResult(let message): message.requestId
        case .filesTextReadResult(let message): message.requestId
        case .filesTextWriteResult(let message): message.requestId
        // relay 尚未啟用,#979 之後才用(同上,只讓 switch 完整)。
        case .relayStatusResult(let message): message.requestId
        case .relayInstallResult(let message): message.requestId
        case .relayRemoveResult(let message): message.requestId
        case .relayAccessResult(let message): message.requestId
        case .antigravityHooksStatusResult(let message): message.requestId
        case .antigravityHooksInstallResult(let message): message.requestId
        case .antigravityHooksRemoveResult(let message): message.requestId
        // 登入 Shell 的推送以 `shell_id` 識別,不對應請求(app 還沒開 shell)。
        case .shellOutput, .shellDetached, .shellClosed, .shellInputModes: nil
        // `queue.changed` 是這條連線的廣播，不對應請求也不屬於串流;Agent 請求的推送屬於串流、沒有請求。
        case .transcriptUpdate, .conversationUpdate, .subscribedEvent, .eventsEnded, .paneTerminalFrame, .paneTerminalClosed, .queueChanged,
             .agentRequestOpened, .agentRequestClosed, .deviceApprovalOpened, .deviceApprovalClosed, .conversationLive: nil
        }
    }
}

extension HostServiceError {
    /// 權杖被拒的錯誤碼;其他碼回 `nil`。
    init?(tokenRejection code: HostServiceProtocol.ErrorCode) {
        switch code {
        case .deviceTokenInvalid: self = .deviceTokenInvalid
        case .deviceTokenRevoked: self = .deviceTokenRevoked
        default: return nil
        }
    }
}

/// 一個請求有沒有寫出到傳輸層。寫出迴圈與放棄請求的呼叫端搶同一個狀態,所以答案不會事後改變。
final class RequestWriteMark: Sendable {
    private enum State { case queued, written, withdrawn }
    private let state = Mutex<State>(.queued)

    /// 寫出前呼叫;已放棄回 `false`,不要寫。
    func claim() -> Bool {
        state.withLock { state in
            if state == .queued { state = .written }
            return state == .written
        }
    }

    /// 放棄這個請求。還沒寫出回 `true`,之後也不會寫。
    func withdraw() -> Bool {
        state.withLock { state in
            if state == .queued { state = .withdrawn }
            return state == .withdrawn
        }
    }
}
