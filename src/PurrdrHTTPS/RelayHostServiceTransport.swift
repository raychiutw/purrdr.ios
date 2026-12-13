import Foundation
import PurrdrCore
import Synchronization

// 中繼模式的傳輸 adapter(#979;purrdr.host#ADR-0027、purrdr.host#ADR-0032)。
// 對上仍是 `HostServiceTransport`:`HTTPSHostConnection` 與主機服務協定完全不知道中間隔了中繼服務。
// 兩個對外的縫(seam),測試以假的中繼換掉,不連網路:
// - `RelayCredentialProviding`:每次連線取得中繼服務網址、房間 id 與這台裝置的 app 金鑰(不經後台);
// - `RelayWireConnecting`:以房間金鑰連上中繼服務的 WebSocket(只收送二進位訊息與中繼的文字通知)。

/// 取得這次連線的房間金鑰憑證(中繼服務網址、房間 id、app 金鑰)。金鑰不進 log。
/// 沒有網址或金鑰(舊設定、金鑰不在這支手機)時丟 `RelayEndpointError.notConfigured`。
public protocol RelayCredentialProviding: Sendable {
    func credential() async throws -> RelayCredential
}

/// 中繼服務 WebSocket 上收到的東西。
public enum RelayWireMessage: Sendable, Equatable {
    /// 主機的資料(中繼已拿掉連線 id 前綴):握手的明文協商與之後的密文。
    case binary(Data)
    /// 中繼服務的控制通知(JSON 文字):`{"type":"peer","state":"up"|"down"}`、`{"type":"dropped","reason":"host_offline"}`。
    case control(String)
    /// 中繼服務關閉連線(帶 close code)。
    case closed(code: Int?)
}

/// 一條連上中繼服務的 WebSocket。
public protocol RelayWireSession: Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> RelayWireMessage
    /// 協定 ping(文字 `ping`,中繼自動回 `pong`,不計費)。
    func sendPing() async throws
    /// 主動關閉:中繼服務才會送 `down` 給主機、釋放 3 個名額之一。
    func close() async
}

public protocol RelayWireConnecting: Sendable {
    /// 連 `<url>/v1/app`,header 帶 `Purrdr-Room` 與 `Purrdr-Relay-Key`(金鑰不放網址)。`url` 是 `wss://<網域>`。
    func connect(to url: URL, room: String, appKey: String) async throws -> any RelayWireSession
}

/// 中繼模式的傳輸。中繼服務網址不內建:取自這台主機配對時記下的設定(`RelayAddress.relayURL`),沒有就 `RelayEndpointError.notConfigured`。
/// `hostPublicKey` 是 app 配對時釘住的主機身分(X25519,32 bytes);不符的主機握手必然失敗。
public struct RelayHostServiceTransport: HostServiceTransport {
    /// 握手(含領憑證與連線)的預設期限;用中繼連線測試的期限以它為底(#1116),不另寫數字。
    public static let defaultHandshakeTimeout: Duration = .seconds(30)
    /// 主機沉默期限(#1211):見 `RelayResumableSession.hostSilenceTimeout`。
    public static let defaultHostSilenceTimeout: Duration = .seconds(45)

    private let hostPublicKey: Data
    private let credentials: any RelayCredentialProviding
    private let connecting: any RelayWireConnecting
    private let handshakeTimeout: Duration
    private let replay: RelayReplaySettings
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: Sleep
    private let deadlineSleep: Sleep
    private let afterComplete: @Sendable () async -> Void
    private let diagnostics: RelayDiagnosticsContext?
    private let hostSilenceTimeout: Duration

    /// `afterComplete` 的預設:什麼都不做(具名常數,不用 closure 字面值當預設,#703)。
    public static let noAfterComplete: @Sendable () async -> Void = { @Sendable in }

    /// - Parameters:
    ///   - replay: 斷線補送的重送緩衝上限(預設與主機端一致:2 MiB、256 則、保留 30 秒)。
    ///   - now: 緩衝與重連期限的時鐘;`sleep` 是重連的等待(測試注入)。
    ///   - deadlineSleep: 握手期限與心跳等 pong 的計時(測試注入;與 `sleep` 分開,因為重連退避常被測試設成立刻返回)。
    ///   - afterComplete: 測試縫:協商完成、`complete()` 通過之後、交出連線之前呼叫,讓測試決定性地重現「期限在這之後才搶到結果」(#1116)。
    public init(
        hostPublicKey: Data, credentials: any RelayCredentialProviding, connecting: any RelayWireConnecting,
        handshakeTimeout: Duration = RelayHostServiceTransport.defaultHandshakeTimeout, replay: RelayReplaySettings = RelayReplaySettings(),
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }, sleep: @escaping Sleep = Sleeping.task,
        deadlineSleep: @escaping Sleep = Sleeping.task, afterComplete: @escaping @Sendable () async -> Void = RelayHostServiceTransport.noAfterComplete,
        diagnostics: RelayDiagnosticsContext? = nil, hostSilenceTimeout: Duration = RelayHostServiceTransport.defaultHostSilenceTimeout
    ) {
        self.hostSilenceTimeout = hostSilenceTimeout
        self.diagnostics = diagnostics
        self.afterComplete = afterComplete
        self.deadlineSleep = deadlineSleep
        self.replay = replay
        self.now = now
        self.sleep = sleep
        self.hostPublicKey = hostPublicKey
        self.credentials = credentials
        self.connecting = connecting
        self.handshakeTimeout = handshakeTimeout
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        let sessionID = RelaySessionID.random()
        // 第一次連線:主機還沒進房(`peer down`)時留在這條連線等 `peer up`(#1197);之後的重連照舊,主機不在線就失敗、交給重連迴圈。
        let first = try await establish(
            bearerToken: bearerToken, request: RelayResumeRequest(sessionID: sessionID, lastReceivedSeq: 0), waitsForHost: true)
        // 之後被中繼服務回收時,以同一個 session id 重連、接回(#982):上層看到的仍是同一條連線。
        return RelayResumableSession(
            first: first, sessionID: sessionID, settings: replay, now: now, sleep: sleep, deadlineSleep: deadlineSleep,
            hostSilenceTimeout: hostSilenceTimeout, diagnostics: diagnostics,
            plaintextError: { data in RelayHandshake.plaintextError(in: data).map { Self.hostServiceError(for: $0) } },
            reestablish: { request in try await self.establish(bearerToken: bearerToken, request: request) })
    }

    /// 取憑證、連中繼服務、握手、送裝置權杖與接回請求、等接回回覆。整段(含取憑證與連線)受握手逾時限制;
    /// 到期立刻返回並關閉 wire,不等卡住的 receive 配合取消(`HostCommandDeadline.run`,#1068)。
    private func establish(
        bearerToken: String, request: RelayResumeRequest, waitsForHost: Bool = false
    ) async throws -> RelayEstablishedLink {
        let attempt = RelayEstablishAttempt()
        let trace = diagnostics.map { RelayWireTrace(context: $0) }
        trace?.emit("dial_started", fields: ["reconnect": waitsForHost ? 0 : 1])
        let credentials = self.credentials
        let connecting = self.connecting
        let hostPublicKey = self.hostPublicKey
        let afterComplete = self.afterComplete
        do {
            // 取消要「同步」記到 attempt:`HostCommandDeadline.run` 是在背景任務裡才取消內層操作,放行卡住的領憑證若搶在那之前,
            // 內層的 `Task.checkCancellation()` 看不到取消、會連進房間把新連線以 4000 踢掉(#1211)。
            return try await withTaskCancellationHandler {
                try await HostCommandDeadline.run(handshakeTimeout, sleep: deadlineSleep) { () async throws -> RelayEstablishedLink in
                    let credential = try await credentials.credential()
                    // 已被取消(`close()`、斷線重撥):不再連進房間。
                    try Task.checkCancellation()
                    if attempt.isAbandoned { throw CancellationError() }
                    trace?.enter("connect")
                    let wire = try await connecting.connect(to: credential.url, room: credential.room, appKey: credential.appKey)
                    trace?.emit("wire_opened", stage: "connect", value: trace?.elapsedMilliseconds)
                    guard attempt.attach(wire) else {
                        await wire.close()
                        throw CancellationError()
                    }
                    let link = try await Self.negotiate(
                        over: wire, hostPublicKey: hostPublicKey, token: bearerToken, request: request, waitsForHost: waitsForHost, trace: trace)
                    guard attempt.complete() else {
                        await wire.close()
                        throw CancellationError()
                    }
                    await afterComplete()
                    if let trace {
                        let live = trace.context.wireConnected()
                        trace.emit(
                            "connected", value: trace.elapsedMilliseconds, fields: ["resumed": link.resumed ? 1 : 0, "live": live])
                    }
                    return link
                }
            } onCancel: {
                attempt.markCancelled()
            }
        } catch {
            // 握手失敗、逾時、取消、relay_device_limit、relay_overloaded 都要主動關閉,中繼才會釋放名額。
            if let wire = attempt.abandon() { await wire.close() }
            if let trace {
                var fields: [String: Int] = ["live": trace.context.live]
                if case RelayConnectionError.closed(let code?) = error { fields["code"] = code }
                let reason = RelayDiagnosticsContext.reason(of: error)
                trace.emit("dial_failed", reason: reason, stage: trace.stage, value: trace.elapsedMilliseconds, fields: fields)
                // 握手期限到:說明卡在哪一階段(等主機上線、等回覆…)。
                if reason == "deadline" { trace.emit("handshake_timeout", stage: trace.stage, value: trace.elapsedMilliseconds) }
                // 被同一支裝置的新連線取代(4000):這條還沒協商完就被踢。
                if case RelayConnectionError.closed(code: 4000) = error {
                    trace.emit("replaced", stage: trace.stage, value: trace.elapsedMilliseconds, fields: ["negotiating": 1])
                }
            }
            throw Self.hostServiceError(for: error)
        }
    }

    /// 握手與協商的失敗對應成上層認得的錯誤。確定性的失敗(裝置已滿、要更新 app、主機身分不符)
    /// 與可重試的(主機忙、連線中斷)用不同的錯誤區分,重連迴圈才不會對前者轟炸。
    static func hostServiceError(for error: any Error) -> any Error {
        if let command = error as? HostCommandError, command == .deadlineExceeded { return HostServiceError.unreachable }
        guard let handshake = error as? RelayHandshakeError else { return error }
        switch handshake {
        case .deviceLimit: return RelayConnectionError.deviceLimit
        case .overloaded: return RelayConnectionError.overloaded
        case .unsupportedSuite: return RelayConnectionError.unsupportedSuite
        case .unsupportedVersion: return RelayConnectionError.unsupportedResumeVersion
        case .unexpectedSuite, .handshakeFailed: return RelayConnectionError.handshakeFailed
        // 主機的其他明文錯誤、看不懂的回覆:可能是暫時的,維持可重試(重連有次數上限)。
        case .hostRejected, .invalidReply: return HostServiceError.connectionLost
        }
    }

    /// 明文協商三步加 Noise 兩則,回加密通道。
    private static func handshake(
        over wire: any RelayWireSession, hostPublicKey: Data, waitsForHost: Bool, trace: RelayWireTrace? = nil
    ) async throws -> RelaySecureChannel {
        try await waitForHost(on: wire, patient: waitsForHost, trace: trace)
        trace?.enter("hello")
        let helloAt = trace?.elapsedMilliseconds
        var handshake = try RelayHandshake()
        try await wire.send(Data(handshake.hello.utf8))
        trace?.emit("hello_sent", stage: "hello")
        let reply = try await nextBinary(from: wire)
        trace?.emit("hello_reply", stage: "hello", value: trace.map { $0.elapsedMilliseconds - (helloAt ?? 0) })
        if let failure = RelayHandshake.plaintextError(in: reply) { throw failure }
        trace?.enter("noise")
        let message1 = try handshake.receive(reply: String(decoding: reply, as: UTF8.self), hostPublicKey: hostPublicKey)
        try await wire.send(message1)
        let message2 = try await nextBinary(from: wire)
        // 主機在第二步之前拒絕時回的是明文錯誤,不是 Noise 訊息。
        if let failure = RelayHandshake.plaintextError(in: message2) { throw failure }
        let channel = try handshake.finish(message2: message2)
        trace?.emit("noise_ok", stage: "noise", value: trace?.elapsedMilliseconds)
        return channel
    }

    /// 送 hello 之前先確認主機在線(#1197)。中繼在 app 連上時一定先送一則 `peer` 通知,連線保持;
    /// 主機缺席(`peer down`)時 app 送的二進位訊息會被中繼丟棄、不補送,所以 `peer down` 期間不能送 hello,
    /// 要等主機進房時的 `peer up`。`patient` 為 false(重連)時 `peer down` 直接當連不上。
    /// 等待沒有自己的期限:受 `establish` 的握手逾時約束(到期丟 `unreachable` 並關線),取消時也立刻結束。
    /// 其他通知(`dropped` 等)略過:這時還沒送過任何資料。
    private static func waitForHost(on wire: any RelayWireSession, patient: Bool, trace: RelayWireTrace? = nil) async throws {
        trace?.enter("host_wait")
        trace?.emit("host_wait_started", stage: "host_wait", fields: ["patient": patient ? 1 : 0])
        while true {
            switch try await wire.receive() {
            case .control(let text):
                let notice = RelayControlNotice(parsing: text)
                trace?.emit("host_notice", reason: notice.diagnosticCode, stage: "host_wait", value: trace?.elapsedMilliseconds)
                switch notice {
                case .peerUp: return
                case .peerDown: if !patient { throw HostServiceError.unreachable }
                case .dropped, .unknown: break
                }
            case .binary: break
            case .closed(let code): throw RelayConnectionError.closed(code: code)
            }
        }
    }

    /// 握手之後:第一個加密訊息是裝置權杖(purrdr.host#ADR-0027),緊接著接回請求,再等主機的接回回覆(purrdr.host#ADR-0029)。
    private static func negotiate(
        over wire: any RelayWireSession, hostPublicKey: Data, token: String, request: RelayResumeRequest, waitsForHost: Bool,
        trace: RelayWireTrace? = nil
    ) async throws -> RelayEstablishedLink {
        var channel = try await handshake(over: wire, hostPublicKey: hostPublicKey, waitsForHost: waitsForHost, trace: trace)
        trace?.enter("resume")
        for frame in [RelayFrame.auth(token), .resumeRequest(request)] {
            for ciphertext in try channel.seal(frame) { try await wire.send(ciphertext) }
        }
        trace?.emit("auth_sent", stage: "resume")
        let negotiationStart = trace?.elapsedMilliseconds ?? 0
        while true {
            let data = try await nextBinary(from: wire)
            let frame: RelayFrame?
            do { frame = try channel.open(data) } catch {
                // 解不開:可能是主機的明文錯誤(`relay_overloaded`),或通道壞了。
                if let plain = RelayHandshake.plaintextError(in: data) { throw plain }
                trace?.emit("decrypt_failed", stage: "resume")
                throw HostServiceError.connectionLost
            }
            switch frame {
            case .resumeReply(.accepted(let resumed, let last)):
                trace?.emit(
                    "resume_reply", stage: "resume", value: trace.map { $0.elapsedMilliseconds - negotiationStart },
                    fields: ["resumed": resumed ? 1 : 0])
                return RelayEstablishedLink(
                    wire: wire, channel: channel, resumed: resumed, peerLastReceived: last, wireSeq: trace?.wire, openedAt: trace?.context.now)
            case .resumeReply(.rejected(let code)):
                trace?.emit("resume_rejected", reason: code == "relay_unsupported_version" ? "unsupported_version" : "rejected", stage: "resume")
                throw code == "relay_unsupported_version" ? RelayConnectionError.unsupportedResumeVersion : RelayConnectionError.handshakeFailed
            case .close: throw HostServiceError.connectionLost
            case .ping:
                for ciphertext in try channel.seal(.pong) { try await wire.send(ciphertext) }
            default: break
            }
        }
    }

    /// 下一則二進位資料;中繼的通知略過(主機不在線時 `dropped` 代表等不到回覆)。
    static func nextBinary(from wire: any RelayWireSession) async throws -> Data {
        while true {
            switch try await wire.receive() {
            case .binary(let data): return data
            case .control(let text):
                if RelayControlNotice(parsing: text).meansHostUnreachable { throw HostServiceError.unreachable }
            case .closed(let code): throw RelayConnectionError.closed(code: code)
            }
        }
    }
}

/// 一次 `establish` 的 wire 與完成狀態:逾時或取消時要關掉已連上(甚至晚到)的 wire;成功交出的路徑不經 catch,所以不會誤關。
package final class RelayEstablishAttempt: Sendable {
    private struct State {
        var wire: (any RelayWireSession)?
        var abandoned = false
    }

    private let state = Mutex(State())

    package init() {}

    /// 連上了;已經放棄就回 false(呼叫端自己關閉它)。
    package func attach(_ wire: any RelayWireSession) -> Bool {
        state.withLock { state in
            guard !state.abandoned else { return false }
            state.wire = wire
            return true
        }
    }

    /// 協商完成、要把連線交出去;已經放棄就回 false。
    package func complete() -> Bool {
        state.withLock { !$0.abandoned }
    }

    /// 已被放棄或取消。
    package var isAbandoned: Bool { state.withLock { $0.abandoned } }

    /// 外層取消:同步標記放棄(不關 wire;連上的 wire 仍由 `abandon()` 交回關閉)。
    package func markCancelled() {
        state.withLock { $0.abandoned = true }
    }

    /// 目前連上、還沒被放棄的 wire。
    package var currentWire: (any RelayWireSession)? { state.withLock { $0.abandoned ? nil : $0.wire } }

    /// 失敗、逾時或取消:回傳連上的 wire 讓呼叫端關閉。
    /// `complete()` 之後期限或取消才搶到結果時也一樣要關:closure 不會再丟錯,走到 catch 就代表 link 被競賽丟棄、沒有交給呼叫端。
    package func abandon() -> (any RelayWireSession)? {
        state.withLock { state in
            state.abandoned = true
            let wire = state.wire
            state.wire = nil
            return wire
        }
    }
}
