import Foundation
import PurrdrCore

// 中繼模式斷線後的序號補送與去重(#982;purrdr.host#ADR-0029,中繼服務本身不暫存任何訊息)。
//
// 中繼服務會回收 WebSocket,主機與 app 常在同一瞬間斷線、1–8 秒內重連;重連後連線與 Noise 都是全新的。
// 這裡讓上層(`HostServiceSession`)看到的仍是同一條 `WebSocketSession`:
// - 每個方向各自一組序號(從 1 起),app 送的訊息先進重送緩衝再送出;
// - 斷線時 `send` 只放進緩衝、不丟錯;`receive` 在背景重連(新憑證、新握手、同一個 session id),
//   回報最後收到的序號,依主機回報的序號補送,沿用原序號與原內容,主機端以序號去重;
// - 接收端以序號去重(重送的丟掉);
// - 補不回來(主機不認得這個 session、緩衝已過期或被丟掉、重連逾時)就丟 `connectionLost`:
//   上層用既有的重新連線重新同步(聊天用游標、終端機重畫),畫面不會卡住。

/// 重連成功、完成接回協商的一條連線(已握手、已送裝置權杖與接回請求、已收到接回回覆)。
package struct RelayEstablishedLink: Sendable {
    package var wire: any RelayWireSession
    package var channel: any RelayFrameChannel
    /// 主機認得這個 session:true 補送;false 是全新的 session(不補送,要重新同步)。
    package var resumed: Bool
    /// 主機回報它連續收到 app 第幾號;app 從這個序號之後補送。
    package var peerLastReceived: UInt64
    /// 診斷用(#1211):這條連線的序號與協商完成的時間;沒開診斷時是 `nil`。
    package var wireSeq: Int?
    package var openedAt: ContinuousClock.Instant?

    package init(
        wire: any RelayWireSession, channel: any RelayFrameChannel, resumed: Bool, peerLastReceived: UInt64,
        wireSeq: Int? = nil, openedAt: ContinuousClock.Instant? = nil
    ) {
        self.wireSeq = wireSeq
        self.openedAt = openedAt
        self.wire = wire
        self.channel = channel
        self.resumed = resumed
        self.peerLastReceived = peerLastReceived
    }
}

/// 握手後的連線,對上是文字訊息的 `WebSocketSession`。加解密、序號與重連狀態集中在 actor 裡。
package actor RelayResumableSession: WebSocketSession {
    /// 一次斷線最多重連幾次(含第一次立刻重連);間隔從 0.5 秒倍增、上限 4 秒,總長不超過緩衝保留時間。
    package static let maximumReconnectAttempts = 12
    /// 心跳送出 ping 後等 pong 的上限:比聊天畫面的快速心跳逾時(5 秒)短,半開的連線由這裡先發現並重連,
    /// 不必等上層把整條連線當成斷線。
    package static let pongTimeout: Duration = .seconds(4)
    /// 主機沉默期限(#1211):加密通道上超過這麼久沒收到主機的任何一個框(含主機服務自己的心跳 ping)就判定這條線壞了、走接回。
    /// 與主機服務的規則一致:它每 15 秒在同一條通道 ping、45 秒沒收到任何東西就斷線(purrdr.host `connection.rs`)。
    /// app 對中繼的 ping 只到中繼服務(中繼自己回 pong),測不到主機,所以要靠這個。
    package static let hostSilenceTimeout: Duration = RelayHostServiceTransport.defaultHostSilenceTimeout
    /// 關閉時送 close 框的期限:半開的連線上送出可能永遠不返回,不能讓 `close()` 跟著卡住(#1211)。
    package static let closeFrameTimeout: Duration = .seconds(2)

    private struct Active {
        var wire: any RelayWireSession
        var channel: any RelayFrameChannel
        var generation: Int
        var wireSeq: Int?
        var openedAt: ContinuousClock.Instant?
        /// 診斷:這條連線的 `closed` 事件記過了(只記一次)。
        var closeNoted = false
    }

    private let sessionID: String
    private let settings: RelayReplaySettings
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: Sleep
    private let deadlineSleep: Sleep
    private let pongTimeoutDuration: Duration
    private let hostSilenceDuration: Duration
    private let plaintextError: @Sendable (Data) -> (any Error)?
    private let reestablish: @Sendable (RelayResumeRequest) async throws -> RelayEstablishedLink
    private let diagnostics: RelayDiagnosticsContext?
    /// 診斷:重連進行中(此時 `close()` 不會取消飛行中的重連,記 `close_during_reconnect`)。
    private var reconnecting = false
    /// 重連進行中的 establish(`close()` 要取消它,不等協商完;#1211)。
    private var establishTask: Task<RelayEstablishedLink, any Error>?
    /// 最近一次收到主機任何框(解密成功)的時間。
    private var lastHostFrameAt: ContinuousClock.Instant

    private var link: Active?
    private var generation = 0
    private var buffer: RelaySendBuffer
    private var received: RelayReceiveState
    private var outbox: [RelayFrame] = []
    private var draining = false
    private var closed = false

    /// - Parameters:
    ///   - first: 第一次連線(`resumed` 應為 false:新的 session)。
    ///   - plaintextError: 解不開的資料是不是主機的明文錯誤(`relay_overloaded` 等)。
    ///   - reestablish: 以同一個 session id 重新領憑證、握手與協商;失敗就丟錯。
    package init(
        first: RelayEstablishedLink, sessionID: String, settings: RelayReplaySettings = RelayReplaySettings(),
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        sleep: @escaping Sleep = Sleeping.task,
        deadlineSleep: @escaping Sleep = Sleeping.task,
        pongTimeout: Duration = RelayResumableSession.pongTimeout,
        hostSilenceTimeout: Duration = RelayResumableSession.hostSilenceTimeout,
        diagnostics: RelayDiagnosticsContext? = nil,
        plaintextError: @escaping @Sendable (Data) -> (any Error)? = { _ in nil },
        reestablish: @escaping @Sendable (RelayResumeRequest) async throws -> RelayEstablishedLink
    ) {
        self.sessionID = sessionID
        self.settings = settings
        self.now = now
        self.sleep = sleep
        self.deadlineSleep = deadlineSleep
        self.pongTimeoutDuration = pongTimeout
        self.hostSilenceDuration = hostSilenceTimeout
        lastHostFrameAt = now()
        self.diagnostics = diagnostics
        self.plaintextError = plaintextError
        self.reestablish = reestablish
        buffer = RelaySendBuffer(settings: settings)
        received = RelayReceiveState(now: now())
        generation = 1
        link = Active(wire: first.wire, channel: first.channel, generation: 1, wireSeq: first.wireSeq, openedAt: first.openedAt)
    }

    // MARK: - WebSocketSession

    package func send(_ text: String) async throws {
        guard !closed else { throw HostServiceError.connectionLost }
        let seq = buffer.push(text, at: now())
        // 斷線中:只放進緩衝,重連後補送;這裡不丟錯,上層不會把請求當成失敗。
        guard link != nil else { return }
        outbox.append(.sequencedText(seq: seq, text: text))
        await drain()
    }

    package func receive() async throws -> WebSocketMessage {
        while true {
            if closed { return .closed(code: 1000) }
            guard let active = link else {
                try await reconnect()
                continue
            }
            let message: RelayWireMessage
            do { message = try await active.wire.receive() } catch {
                if error is CancellationError { throw error }
                await linkFailed(active.generation, reason: "receive_failed")
                continue
            }
            // 送出那一邊已經發現這條線壞了(並關掉它):收到的任何東西都不算數。
            guard link?.generation == active.generation else { continue }
            switch message {
            case .closed(let code):
                if Self.isRecycle(code) {
                    await linkFailed(active.generation, reason: "recycle", code: code)
                } else {
                    // 額度用完(4429)等中繼的明確結束:不重連。
                    noteClosed(generation: active.generation, reason: code == 4000 ? "replaced" : "peer_closed", code: code)
                    closed = true
                    return .closed(code: code)
                }
            case .control(let text):
                // 主機離線(`peer down`):這條線等不到東西,重連(主機回來後 1–8 秒內接得回)。
                if RelayControlNotice(parsing: text) == .peerDown { await linkFailed(active.generation, reason: "peer_down") }
            case .binary(let data):
                if let delivered = try await handle(data, on: active.generation) { return delivered }
            }
        }
    }

    /// 心跳:等到 pong 才算(`WebSocketSession.sendPing` 的契約);`pongTimeout` 內沒有 pong 就當這條線半開,
    /// 關掉它並重連、補送。斷線重連期間不當成失敗(重連自己有期限)。
    package func sendPing() async throws {
        guard let active = link else { return }
        // 中繼自己會回 pong,測不到主機:主機太久沒有任何框就當這條線壞了,走接回(接不回來由上層重建)。
        let silent = now() - lastHostFrameAt
        if silent > hostSilenceDuration {
            emit("host_silent", wire: active.wireSeq, value: Self.milliseconds(silent))
            await linkFailed(active.generation, reason: "host_silent")
            return
        }
        // 順便補送還沒確認的 ack,對方才能丟掉緩衝。
        if received.hasUnacknowledged { enqueueAck() }
        await drain()
        let wire = active.wire
        do {
            try await HostCommandDeadline.run(pongTimeoutDuration, sleep: deadlineSleep) { try await wire.sendPing() }
        } catch {
            if error is CancellationError { throw error }
            emit("ping_timeout", wire: active.wireSeq)
            await linkFailed(active.generation, reason: "ping_timeout")
        }
    }

    package func close() async {
        guard !closed else { return }
        closed = true
        guard let active = link else {
            // 重連進行中:取消飛行中的 establish(它會關掉已開的 wire,不會再以同一個 dev 連進房間把新連線踢掉,#1211)。
            if reconnecting { emit("close_during_reconnect") }
            establishTask?.cancel()
            return
        }
        noteClosed(generation: active.generation, reason: "app_close")
        link = nil
        outbox.removeAll()
        var channel = active.channel
        if let sealed = try? channel.seal(.close(code: 1000, reason: "")) {
            let wire = active.wire
            // 半開的連線上 send 可能不返回:有期限,到了就直接關線。
            try? await HostCommandDeadline.run(Self.closeFrameTimeout, sleep: deadlineSleep) {
                for ciphertext in sealed { try await wire.send(ciphertext) }
            }
        }
        await active.wire.close()
    }

    // MARK: - 收

    /// 處理一則密文;有文字要交給上層時回傳。
    private func handle(_ data: Data, on generation: Int) async throws -> WebSocketMessage? {
        let frame: RelayFrame?
        do { frame = try openFrame(data) } catch {
            // 解不開:可能是主機的明文錯誤(`relay_overloaded`),或通道壞了。
            if let failure = plaintextError(data) {
                closed = true
                await dropLink(reason: "host_error")
                throw failure
            }
            await linkFailed(generation, reason: "decrypt_failed")
            return nil
        }
        lastHostFrameAt = now()
        switch frame {
        case .sequencedText(let seq, let text):
            switch received.arrive(seq) {
            case .deliver:
                if received.ackDue(at: now()) { enqueueAck() }
                await drain()
                return .text(text)
            case .duplicate:
                // 重送的:已經交給上層過了,丟掉。
                if received.ackDue(at: now()) { enqueueAck() }
                await drain()
            case .gap:
                await linkFailed(generation, reason: "sequence_gap")
            }
        case .ack(let through):
            buffer.acknowledge(through: through)
        case .ping:
            outbox.append(.pong)
            await drain()
        case .close(let code, _):
            closed = true
            await dropLink(reason: "peer_close_frame", code: Int(code))
            return .closed(code: Int(code))
        case .text:
            // 協商接回之後主機只送有序號的文字;收到沒序號的是對方違反協定。
            await linkFailed(generation, reason: "protocol_violation")
        case .pong, .auth, .resumeRequest, .resumeReply, .none:
            break
        }
        return nil
    }

    private func openFrame(_ data: Data) throws -> RelayFrame? {
        guard link != nil else { return nil }
        return try link?.channel.open(data) ?? nil
    }

    private func sealFrame(_ frame: RelayFrame) throws -> [Data] {
        guard link != nil else { return [] }
        return try link?.channel.seal(frame) ?? []
    }

    private func enqueueAck() {
        outbox.append(.ack(received.lastReceived))
        received.acknowledged(at: now())
    }

    // MARK: - 送

    /// 依序送出 outbox 的框(同時只有一個迴圈在送,多段訊息的分段不會被別的訊息插進來)。
    private func drain() async {
        guard !draining else { return }
        draining = true
        defer { draining = false }
        while !outbox.isEmpty, let active = link {
            let frame = outbox.removeFirst()
            let sealed: [Data]
            do { sealed = try sealFrame(frame) } catch {
                await linkFailed(active.generation, reason: "seal_failed")
                return
            }
            do {
                for ciphertext in sealed { try await active.wire.send(ciphertext) }
            } catch {
                await linkFailed(active.generation, reason: "send_failed")
                return
            }
        }
    }

    // MARK: - 斷線與重連

    /// 中繼服務回收連線時的關閉碼(沒有碼、going away、異常、內部錯誤、重啟):重連。
    private static func isRecycle(_ code: Int?) -> Bool {
        guard let code else { return true }
        return [1001, 1005, 1006, 1011, 1012, 1013].contains(code)
    }

    /// 這條線壞了:關掉它、丟掉還沒送的框(重連後從重送緩衝依序號整批補送)。
    private func linkFailed(_ failed: Int, reason: String, code: Int? = nil) async {
        guard link?.generation == failed else { return }
        emit("link_failed", reason: reason, wire: link?.wireSeq, fields: code.map { ["code": $0] } ?? [:])
        await dropLink(reason: reason, code: code)
    }

    private func dropLink(reason: String, code: Int? = nil) async {
        guard let active = link else { return }
        noteClosed(generation: active.generation, reason: reason, code: code)
        link = nil
        outbox.removeAll()
        await active.wire.close()
    }

    /// 重連的錯誤是否重試也沒用(額度、裝置已滿、沒開通、配對失效、版本不合、握手被拒、拿不到中繼網址、被取消)。
    static func isFatal(_ error: any Error) -> Bool {
        if error is CancellationError || error is RelayEndpointError { return true }
        guard let relay = error as? RelayConnectionError else { return false }
        switch relay {
        // 裝置已滿、確定性的握手失敗(主機身分不符、被拒)重試也不會好,不轟炸(#980)。
        case .quotaExhausted, .notEnabled, .pairingInvalid, .unsupportedSuite, .unsupportedResumeVersion, .deviceLimit, .handshakeFailed:
            return true
        // 4429 是額度用完的明確結束;其他關閉碼(例如被回收的 1006)可以重試。
        case .closed(let code): return code == RelayConnectionError.quotaCloseCode
        // 主機忙:重連有次數上限。
        case .overloaded: return false
        }
    }

    /// 重連並接回;補不回來或逾時丟 `connectionLost`(上層重新連線、重新同步)。
    private func reconnect() async throws {
        reconnecting = true
        defer { reconnecting = false }
        let deadline = now().advanced(by: settings.retention)
        var attempt = 0
        while !closed {
            let request = RelayResumeRequest(sessionID: sessionID, lastReceivedSeq: received.lastReceived)
            let established: RelayEstablishedLink
            let attemptStart = diagnostics?.now
            emit("resume_attempt", fields: ["attempt": attempt + 1])
            do {
                let reestablish = self.reestablish
                let task = Task { try await reestablish(request) }
                establishTask = task
                defer { establishTask = nil }
                established = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            } catch {
                // 被 `close()` 取消:不是失敗,結束(不記失敗、不重試)。
                if closed { return }
                let elapsed = attemptStart.flatMap { start in diagnostics?.milliseconds(since: start) }
                emit(
                    "resume_failed", reason: RelayDiagnosticsContext.reason(of: error), value: elapsed,
                    fields: ["attempt": attempt + 1, "fatal": Self.isFatal(error) ? 1 : 0])
                if Self.isFatal(error) {
                    closed = true
                    throw error
                }
                attempt += 1
                if attempt >= Self.maximumReconnectAttempts || now() >= deadline {
                    emit("reconnect_exhausted", reason: attempt >= Self.maximumReconnectAttempts ? "attempts" : "deadline", fields: ["attempt": attempt])
                    closed = true
                    throw HostServiceError.connectionLost
                }
                let wait = Self.backoff(afterAttempt: attempt)
                emit("reconnect_backoff", value: Int(wait.components.seconds * 1000 + wait.components.attoseconds / 1_000_000_000_000_000), fields: ["attempt": attempt])
                try await sleep(wait)
                continue
            }
            received.acknowledged(at: now())
            if closed {
                // 重連進行中被關閉:協商完成才發現,這條連線是殘留的(會把新連線以 4000 踢掉)。
                emit("orphaned_after_close", wire: established.wireSeq, value: attemptStart.flatMap { start in diagnostics?.milliseconds(since: start) })
                noteClosed(of: established, reason: "orphaned_after_close")
                await established.wire.close()
                return
            }
            // 接不回來(主機不認得、緩衝補不回來)不是重試能解決的:丟 connectionLost 讓上層重新同步。
            try await install(established, attempt: attempt + 1, attemptStart: attemptStart)
            return
        }
    }

    static func backoff(afterAttempt attempt: Int) -> Duration {
        .milliseconds(min(500 << min(attempt - 1, 4), 4000))
    }

    /// 接回:主機認得就依它回報的序號補送;不認得、補不回來都放棄這條 session。
    private func install(_ established: RelayEstablishedLink, attempt: Int, attemptStart: ContinuousClock.Instant?) async throws {
        let replay = established.resumed ? buffer.replay(after: established.peerLastReceived, at: now()) : nil
        guard established.resumed, let replay else {
            // 主機不認得這個 session(要重新同步),或重送緩衝補不回來。
            emit(
                "resume_failed", reason: established.resumed ? "buffer_gap" : "host_unknown_session", wire: established.wireSeq,
                fields: ["attempt": attempt, "fatal": 1])
            noteClosed(of: established, reason: "not_resumed")
            closed = true
            await established.wire.close()
            throw HostServiceError.connectionLost
        }
        emit(
            "resume_ok", wire: established.wireSeq, value: attemptStart.flatMap { start in diagnostics?.milliseconds(since: start) },
            fields: ["attempt": attempt, "replayed": replay.count])
        buffer.acknowledge(through: established.peerLastReceived)
        generation += 1
        lastHostFrameAt = now()
        link = Active(
            wire: established.wire, channel: established.channel, generation: generation, wireSeq: established.wireSeq,
            openedAt: established.openedAt)
        outbox = replay.map { RelayFrame.sequencedText(seq: $0.seq, text: $0.text) }
        await drain()
    }

    // MARK: - 診斷(#1211):只記固定代碼與數字,不改任何流程

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    private func emit(_ code: String, reason: String? = nil, wire: Int? = nil, value: Int? = nil, fields: [String: Int] = [:]) {
        diagnostics?.emit(RelayDiagnosticEvent(code, reason: reason, wire: wire, value: value, fields: fields))
    }

    /// 連線結束:記 `closed`(關閉碼、存活毫秒、結束後的存活數);關閉碼 4000 另記 `replaced`。每條連線只記一次。
    private func noteClosed(generation: Int, reason: String, code: Int? = nil) {
        guard let diagnostics, let active = link, active.generation == generation, !active.closeNoted, let wire = active.wireSeq else { return }
        link?.closeNoted = true
        recordClosed(wire: wire, openedAt: active.openedAt, reason: reason, code: code, diagnostics: diagnostics)
    }

    /// 還沒裝進 `link` 的連線(重連完成後才發現不用了)結束。
    private func noteClosed(of established: RelayEstablishedLink, reason: String) {
        guard let diagnostics, let wire = established.wireSeq else { return }
        recordClosed(wire: wire, openedAt: established.openedAt, reason: reason, code: nil, diagnostics: diagnostics)
    }

    private func recordClosed(wire: Int, openedAt: ContinuousClock.Instant?, reason: String, code: Int?, diagnostics: RelayDiagnosticsContext) {
        let alive = openedAt.map { diagnostics.milliseconds(since: $0) }
        let live = diagnostics.wireClosed()
        var fields = ["live": live]
        if let code { fields["code"] = code }
        emit("closed", reason: reason, wire: wire, value: alive, fields: fields)
        if code == 4000 { emit("replaced", wire: wire, value: alive, fields: ["live": live]) }
    }
}
