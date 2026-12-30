import Foundation
import PurrdrCore
import Synchronization

/// HTTPS 連線方式的主機連線(ADR-0010):單一 WSS 連到主機服務，帶裝置權杖;herdr 請求換成主機服務協定的窄 API。
///
/// - 第一個操作時才撥號並握手(`hello`);斷線後下一個操作重新撥號，進行中的請求不重送。
/// - 心跳(`heartbeat`)逾時視同斷線：進行中的請求與事件串流以 `connectionLost` 結束。
/// - 權杖被拒(無效、已撤銷)後，同一個權杖不再撥號，直到存了新的權杖(重新配對):不會無限重連。
/// - 型別化操作直接對應主機服務訊息(`HTTPSTypedOperations.swift`);協定沒有對應的操作丟 `HostServiceError.unsupported`。
/// - Pane 終端機是同一條 WSS 上的串流(`openPaneTerminal`)。
public actor HTTPSHostConnection: HostConnection {
    private let deviceToken: @Sendable () async throws -> String?
    private let transport: any HostServiceTransport
    /// 只停一個背景子代理(#1722);只有 Demo 傳輸有。
    let subagentStopper: (any SubagentStopping)?
    /// 流量計量(#353):WebSocket 收送的訊息位元組;建立後才接上也算。
    private let trafficSink: TrafficSink
    private let appVersion: String?
    private let deviceName: String?
    /// 握手帶給主機服務的 app 版本(測試確認 SSH 橋接與 HTTPS 一樣有帶,#783)。
    package var handshakeAppVersion: String? { appVersion }
    package var handshakeDeviceName: String? { deviceName }
    private let heartbeat: HostServiceHeartbeat
    private let quickHeartbeat: HostServiceHeartbeat
    /// 要求快速偵測斷線的次數(聊天畫面可見)。
    private var quickDetectionRequests = 0
    private var currentHeartbeat: HostServiceHeartbeat { quickDetectionRequests > 0 ? quickHeartbeat : heartbeat }
    private let sleep: Sleep
    private var session: HostServiceSession?
    private var welcome: HostServiceProtocol.Welcome?
    /// herdr 還沒準備好的原因;`nil` 是可用。
    private var herdrUnreadiness: HerdrUnreadiness?
    /// 已知的 herdr 版本,只存在這裡;`nil` 是不知道。
    private var herdrServerVersion: String?
    /// 這次握手後已讀到過清單(herdr 變成沒好就重算):版本仍不知道時,`herdrVersion()` 不再為它讀清單。
    private var hasListedHerdr = false
    /// 寫入上面那些 herdr 狀態的那次握手的連線;別條連線晚到的回覆不寫。
    private var handshakeSession: HostServiceSession?
    /// 進行中的「讀清單取版本」,併發的 `herdrVersion()` 共用。
    private var herdrVersionRead: Task<Void, any Error>?
    /// 走到共用讀取的呼叫數(測試用它確認併發的呼叫都到了)。
    private(set) var herdrVersionCallers = 0
    private var connecting: Task<HostServiceSession, any Error>?
    private var rejection: RejectedToken?
    /// 連線診斷(#689):撥號、握手、結束原因與壽命。
    private let diagnostics: HTTPSConnectionDiagnostics?
    /// 中繼模式的診斷(#1211):請求逾時、重建 session;只有中繼連線給。
    private let diagnosticsHolder: Mutex<RelayDiagnosticsContext?>
    private var relayDiagnostics: RelayDiagnosticsContext? { diagnosticsHolder.withLock { $0 } }
    private let lastEndCode = LastEndCode()
    /// 重建的退避(#1211、#1219):被中繼取代(4000)與連上後等不到 welcome 都不立刻重撥。
    private let redialBackoff = RedialBackoff()
    private let welcomeTimeout: Duration
    private let clockNow: @Sendable () -> ContinuousClock.Instant
    private var hasOpenedBefore = false
    /// 撥號事件(#1496):只從 `open()` 與它登記的結束觀察者送出。
    private let dialEvents = DialEventSink()
    /// 單次撥號超過這麼久送 `dialStalled`(同 `HostUpdates.stuckThreshold`)。
    private let dialStallThreshold: Duration
    /// 開傳輸(SSH 橋接、WebSocket 升級、中繼握手)的整體期限:每次撥號都有期限(#1496)。
    private let dialDeadline: Duration
    /// 耗時記錄的出口(建立後才接上也算)。
    let timingSink = TimingSinkHolder()
    private var dialCount = 0
    /// 追蹤中的對話紀錄(路徑 → 追蹤)。見 `HTTPSTranscripts.swift`。
    var transcriptFollows: [String: TranscriptFollow] = [:]
    /// 追蹤串流(`followTranscript`,路徑 → 串流)。同一個路徑只有一個。
    var transcriptStreams: [String: TranscriptStream] = [:]
    /// 列表預覽定位到的對話紀錄(主機服務只認得這條連線定位過的;連線結束時清空)。
    var previewLocations: [TranscriptLocation: PreviewLocation] = [:]
    /// 聊天定位到的對話紀錄是哪個 session(路徑 → session)。跨連線保留：重新連線後主機服務不認得舊連線定位的路徑，
    /// 以它重新定位(`relocatingIfNeeded`)。
    var transcriptSessions: [String: HostServiceProtocol.SessionReference] = [:]

    /// 被拒的權杖與原因(同一個權杖不再撥號)。
    private struct RejectedToken {
        var deviceToken: String
        var error: HostServiceError
    }

    /// - Parameters:
    ///   - deviceToken: 撥號時才讀(Keychain);`nil` 表示還沒配對。
    ///   - heartbeat: WSS 心跳的間隔與逾時(測試用短的)。
    ///   - quickHeartbeat: 快速偵測斷線(聊天畫面可見)時的心跳。
    ///   - sleep: 期限與心跳計時用(測試注入)。
    public init(
        address: HostServiceAddress, deviceToken: @escaping @Sendable () async throws -> String?,
        transport: any WebSocketConnecting = URLSessionHostServiceTransport(), appVersion: String? = nil,
        deviceName: String? = nil,
        heartbeat: HostServiceHeartbeat = .standard, quickHeartbeat: HostServiceHeartbeat = .quick, sleep: @escaping Sleep = Sleeping.task,
        traffic: TrafficRecording? = nil, diagnostics: HTTPSConnectionDiagnostics? = nil
    ) {
        self.init(
            transport: WebSocketHostServiceTransport(address: address, connecting: transport), deviceToken: deviceToken,
            appVersion: appVersion, deviceName: deviceName, heartbeat: heartbeat, quickHeartbeat: quickHeartbeat, sleep: sleep, traffic: traffic, diagnostics: diagnostics)
    }

    /// 經任一傳輸 adapter 連主機服務(ADR-0018):HTTPS 或 SSH 橋接，上面的協定相同。
    /// - Parameter deviceToken: 撥號時才取;SSH 主機可在這裡先換權杖(`SSHHostServiceDeviceToken`)。`nil` 表示還沒配對。
    public init(
        transport: any HostServiceTransport, deviceToken: @escaping @Sendable () async throws -> String?, appVersion: String? = nil,
        deviceName: String? = nil, heartbeat: HostServiceHeartbeat = .standard, quickHeartbeat: HostServiceHeartbeat = .quick, sleep: @escaping Sleep = Sleeping.task,
        traffic: TrafficRecording? = nil, diagnostics: HTTPSConnectionDiagnostics? = nil,
        relayDiagnostics: RelayDiagnosticsContext? = nil, welcomeTimeout: Duration = HTTPSHostConnection.defaultWelcomeTimeout,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        dialStallThreshold: Duration = .seconds(15), dialDeadline: Duration = HTTPSHostConnection.defaultDialDeadline
    ) {
        self.dialDeadline = dialDeadline
        self.dialStallThreshold = dialStallThreshold
        self.welcomeTimeout = welcomeTimeout
        clockNow = now
        self.diagnostics = diagnostics
        diagnosticsHolder = Mutex(relayDiagnostics)
        trafficSink = TrafficSink(traffic)
        self.deviceToken = deviceToken
        self.transport = MeteredHostServiceTransport(base: transport, sink: trafficSink)
        subagentStopper = transport as? any SubagentStopping
        self.appVersion = appVersion
        self.deviceName = deviceName
        self.heartbeat = heartbeat
        self.quickHeartbeat = quickHeartbeat
        self.sleep = sleep
    }

    /// 連上(加密通道建立)後等主機服務 welcome 的期限(#1211):逾時就拆掉連線、由上層重建。
    public static let defaultWelcomeTimeout: Duration = HostCommandDeadline.standard

    /// 開傳輸的期限(#1496):與 welcome 期限一致。到期以連不上結束並拆掉晚到的連線。
    public static let defaultDialDeadline: Duration = HostCommandDeadline.standard

    /// 接上共用層的診斷(#1211、#1219):三種傳輸(HTTPS、SSH 橋接、中繼)的連線都經這裡記撥號、welcome、請求逾時與結束。
    /// 要在第一次撥號之前接上。
    public nonisolated func attachDiagnostics(_ context: RelayDiagnosticsContext?) {
        diagnosticsHolder.withLock { $0 = context }
    }

    /// 接上撥號事件(#1496、spec #1494):三種傳輸共用。要在第一次撥號之前接上;`nil` 取消。
    /// 沒接時不排「撥號卡住」的計時。
    public nonisolated func attachDialEvents(_ sink: (@Sendable (DialEvent) -> Void)?) {
        dialEvents.attach(sink)
    }

    /// 接上關鍵請求的耗時記錄(#689);沒接時不記。
    public nonisolated func attachTimings(_ sink: OperationTimingSink?) {
        timingSink.attach(sink)
    }

    /// 主機身分釘選(purrdr.ios#903):每次握手驗簽章並比對已釘的指紋;用 `configure` 設定 pin。
    public nonisolated let identityPinning = HostIdentityPinning()

    /// 接上流量計量(#353)。
    public nonisolated func attachTraffic(_ recording: TrafficRecording?) {
        trafficSink.attach(recording)
    }

    /// 握手得到的主機服務與 herdr 伺服器資訊(連線測試顯示用)。
    public func hostServiceInfo() async throws -> HostServiceProtocol.Welcome {
        _ = try await liveSession()
        guard let welcome else { throw HostServiceError.unexpectedResponse }
        return welcome
    }

    /// herdr 現在能不能用:握手是初值,之後由查詢結果更新(purrdr.host ADR-0040:變成 ready 後同一條連線直接可用)。
    var herdrReadiness: HerdrUnreadiness? { herdrUnreadiness }

    /// `session` 是帶回這則回覆的連線:不是目前這次握手的(晚到的舊回覆)就不寫狀態。
    func noteHerdr(_ unreadiness: HerdrUnreadiness?, from session: HostServiceSession) {
        guard handshakeSession === session else { return }
        herdrUnreadiness = unreadiness
        if unreadiness != nil { hasListedHerdr = false }
    }

    /// 握手是初值,之後由 `agents.list` 的回覆取代(purrdr.host#472:握手後才裝好或更新的 herdr 不必重連)。
    var knownHerdrVersion: String? { herdrServerVersion }

    /// 版本不知道、也還沒為它讀過清單。
    var needsHerdrVersionRead: Bool { herdrServerVersion == nil && !hasListedHerdr }

    func noteHerdrList(_ server: HostServiceProtocol.HerdrServer?, from session: HostServiceSession) {
        guard handshakeSession === session else { return }
        hasListedHerdr = true
        noteHerdrServer(server)
    }

    /// 沒帶或空字串是這次沒問到(舊版主機服務也沒有):保留已知值。
    func noteHerdrServer(_ server: HostServiceProtocol.HerdrServer?) {
        guard let version = server?.version, !version.isEmpty else { return }
        herdrServerVersion = version
    }

    /// 握手時主機服務回報的唯讀。
    public func isReadOnlyDevice() async throws -> Bool {
        try await hostServiceInfo().readOnly
    }

    public func hostServiceVersion() async throws -> String? {
        try await hostServiceInfo().hostServiceVersion
    }

    public func hostServiceID() async throws -> String? {
        try await hostServiceInfo().hostId
    }

    /// 主機服務 0.7.0 起在送出前比對(`HostServiceFeature.sendExpectations`);更舊的不認得這些欄位，不帶。
    /// 連不上時回 `false`:接著的送出自己會回報連線錯誤。
    public func checksSendExpectations() async -> Bool {
        HostServiceRequirement.isSatisfied(by: (try? await hostServiceVersion()) ?? nil)
    }

    /// 送出識別碼(purrdr.host#133)在最低需求的主機服務(0.19.0)就有;更舊的主機服務本來就不能用(會請使用者更新)。
    /// 不必先連上才知道:斷線時正是要靠它重送。
    public func supportsIdempotentSend() async -> Bool { true }

    /// 讀 `welcome.features`;連不上是 `nil`(不知道);沒有 `features` 欄位的舊主機等於都沒宣告。
    public func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? {
        guard let welcome = try? await hostServiceInfo() else { return nil }
        return feature.isAdvertised(in: welcome.features ?? [])
    }

    /// 主機服務版本不足時丟 `HostServiceError.hostServiceUpdateRequired`;門檻見 `HostServiceRequirement`。
    /// 一律在送出前、`withDeadline` 外呼叫(撥號與握手各有自己的期限)。
    public func requireHostService(_ feature: HostServiceFeature) async throws {
        let installed = try await hostServiceVersion()
        guard HostServiceRequirement.isSatisfied(by: installed) else {
            throw HostServiceError.hostServiceUpdateRequired(feature, installedVersion: installed)
        }
    }

    // MARK: - Agent 事件串流

    /// 事件訂閱(`events.subscribe`):主機接受後第一項是 `.subscriptionStarted`,之後是事件;
    /// 主機端結束串流(`events_lost` 是 `HerdrError.herdr`)或連線結束(含心跳逾時)時串流跟著結束，上層據此重連對帳。
    /// 呼叫端不再讀時通知主機服務關掉那條串流，連線留給其他操作。
    public func subscribeToEvents(_ subscriptions: [PurrdrCore.EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error> {
        let wire = subscriptions.map { HostServiceProtocol.EventSubscription(event: $0.type.rawValue, paneId: $0.paneID) }
        let subscribed = try await withDeadline(HostCommandDeadline.standard) {
            try await self.subscribeEvents(wire)
        }
        let (session, streamID) = (subscribed.session, subscribed.streamID)
        let (events, continuation) = AsyncThrowingStream<HerdrEvent, any Error>.makeStream()
        continuation.yield(.subscriptionStarted)
        let forwarding = Task {
            do {
                for try await message in subscribed.messages {
                    switch message {
                    case .subscribedEvent(let event):
                        continuation.yield(.event(name: event.event, paneID: event.paneId))
                    case .eventsEnded(let ended):
                        if let code = ended.code {
                            throw Self.error(for: .init(code: code, message: ended.message ?? "", herdrCode: ended.herdrCode))
                        }
                    default:
                        continue
                    }
                }
                continuation.finish()
            } catch {
                self.noteEnding(error, of: session)
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in
            forwarding.cancel()
            Task { await self.unsubscribeEvents(streamID, on: session) }
        }
        return events
    }

    /// 主機接受的事件串流。
    private struct EventSubscription: Sendable {
        var session: HostServiceSession
        var streamID: String
        var messages: HostServiceSession.Messages
    }

    private func subscribeEvents(_ subscriptions: [HostServiceProtocol.EventSubscription]) async throws -> EventSubscription {
        let session = try await liveSession()
        let streamID = await session.makeStreamID()
        let messages = await session.openStream(streamID)
        do {
            let reply = try await send(on: session) { .eventsSubscribe(.init(requestId: $0, streamId: streamID, subscriptions: subscriptions)) }
            guard case .eventsSubscribeResult = reply else { throw HostServiceError.unexpectedResponse }
        } catch {
            await session.closeStream(streamID)
            // 取消時請求可能已送達、主機已開了串流：不等待地請它關掉。
            if error is CancellationError {
                Task { _ = try? await session.request { .eventsUnsubscribe(.init(requestId: $0, streamId: streamID)) } }
            }
            throw error
        }
        return EventSubscription(session: session, streamID: streamID, messages: messages)
    }

    /// 呼叫端不再讀：串流還開著就請主機服務關掉(主機端已結束或連線已斷就不必)。
    private func unsubscribeEvents(_ streamID: String, on session: HostServiceSession) async {
        guard await session.closeStream(streamID) else { return }
        _ = try? await session.request { .eventsUnsubscribe(.init(requestId: $0, streamId: streamID)) }
    }

    // MARK: - 對話紀錄

    /// 請主機服務停止追蹤這個對話紀錄。
    public func stopFollowingTranscript(path: String) async {
        transcriptStreams.removeValue(forKey: path)?.continuation.finish()
        guard let follow = transcriptFollows.removeValue(forKey: path) else { return }
        await stopFollowing(follow)
    }

    // MARK: - Pane 終端機

    /// 主機服務以子行程執行 `herdr terminal session control`(唯讀裝置是 observe)並轉接畫面更新(#61、ADR-0005)。
    /// 與 Agent 列表共用同一條 WSS;WSS 斷線時以 `.disconnected` 結束。開啟有期限(含撥號與握手)。
    public func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool, userOpened: Bool) async throws -> PaneTerminalConnection {
        let opened = try await withDeadline(HostCommandDeadline.standard) {
            try await self.openTerminalStream(target: target, columns: columns, rows: rows, takeover: takeover, userOpened: userOpened)
        }
        let (events, continuation) = AsyncStream<PaneTerminalEvent>.makeStream()
        let releaseMark = TerminalReleaseMark()
        let relay = Task {
            do {
                for try await message in opened.messages {
                    var advertisesCodes: Bool?
                    if case .paneTerminalClosed(let closed) = message, closed.code == nil {
                        advertisesCodes = await self.hostAdvertises(.paneTerminalCloseCodes)
                    }
                    guard let event = PaneTerminalStreamEvent.make(
                        message, hostAdvertisesCodes: advertisesCodes, releaseRequested: releaseMark.isRequested) else { continue }
                    continuation.yield(event)
                    if case .frame = event { continue }
                    continuation.finish()
                    return
                }
            } catch {}
            // 沒有 pane.terminal.closed 就結束(連線結束時串流以錯誤結束):WSS 斷了，可以重新連線。
            continuation.yield(.disconnected)
            continuation.finish()
        }
        let supportsReplay = HostServiceFeature.terminalReplay.isAdvertised(in: try? await hostServiceInfo().features)
        let transport = HostServiceTerminalTransport(
            session: opened.session, streamID: opened.result.streamId, target: target, supportsReplay: supportsReplay,
            releaseMark: releaseMark)
        continuation.onTermination = { termination in
            relay.cancel()
            // 呼叫端不再讀：請主機結束 terminal 子行程，不留到 WSS 斷線。
            if case .cancelled = termination { Task { await transport.release() } }
        }
        return PaneTerminalConnection(events: events, transport: transport, isViewOnly: opened.result.readOnly)
    }

    /// 主機開好的 Pane 終端機串流。
    private struct OpenedTerminal: Sendable {
        var session: HostServiceSession
        var result: HostServiceProtocol.PaneTerminalOpenResult
        var messages: HostServiceSession.Messages
    }

    private func openTerminalStream(target: String, columns: Int, rows: Int, takeover: Bool, userOpened: Bool) async throws -> OpenedTerminal {
        let session = try await liveSession()
        let opened: HostServiceSession.StreamReply
        do {
            opened = try await session.requestStream(
                { .paneTerminalOpen(.init(
                    requestId: $0, target: target, columns: columns, rows: rows, takeover: takeover,
                    userOpened: userOpened ? true : nil)) },
                closing: { .paneTerminalClose(.init(streamId: $0)) })
        } catch {
            noteEnding(error, of: session)
            throw error
        }
        switch opened.reply {
        case .paneTerminalOpenResult(let result): return OpenedTerminal(session: session, result: result, messages: opened.messages)
        case .errorMessage(let error): throw Self.error(for: error)
        default: throw HostServiceError.unexpectedResponse
        }
    }

    public func allowTailscaleCheckRetry() async {
        await transport.allowTailscaleCheckRetry()
    }

    /// 永久關閉(連線方式改變、主機刪除,#1211):取消進行中的撥號並關閉連線,之後這個物件不再撥號
    /// (還握著它的舊輪詢不會以舊權杖重新連線)。
    public func retire() async {
        dialEvents.close()
        retired = true
        await disconnect()
    }

    private var retired = false

    public func disconnect() async {
        let current = session
        session = nil
        welcome = nil
        // 使用者或網路變更要求的重撥不受退避限制;進行中的撥號一併取消(不留殘留連線,#1211)。
        redialBackoff.reset()
        let dialing = connecting
        connecting = nil
        dialing?.cancel()
        herdrVersionRead = nil
        // 主機服務在連線結束時停止這條連線的所有追蹤。
        transcriptFollows = [:]
        previewLocations = [:]
        await current?.close()
    }

    // MARK: - 連線

    /// 送出請求;權杖被拒時記下來。
    func send(_ make: @Sendable (String) -> HostServiceProtocol.ClientMessage) async throws -> HostServiceProtocol.ServerMessage {
        try await send(on: liveSession(), make)
    }

    /// 會改變主機、而且呼叫端要分清做了沒有的請求(清除裝置授權、回答核准與提問、新裝置核准)。三種傳輸共用。
    /// 沒寫出(撥號失敗、還排在佇列裡就逾時)與主機明確的拒絕照原錯誤丟;寫出後沒收到回覆丟 `HostRequestOutcomeUnknown`。
    func sendConfirmingOutcome(
        deadline: Duration, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await sendConfirmingOutcomeKeepingErrors(deadline: deadline, make)
        if case .errorMessage(let message) = reply { throw Self.error(for: message) }
        return reply
    }

    /// 同 `sendConfirmingOutcome`,主機服務的錯誤訊息原樣回傳(`.errorMessage`),由呼叫端依操作對應。
    func sendConfirmingOutcomeKeepingErrors(
        deadline: Duration, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let mark = RequestWriteMark()
        let reply: HostServiceProtocol.ServerMessage
        do {
            reply = try await withDeadline(deadline) {
                let session = try await self.liveSession()
                do {
                    return try await session.request(make, mark: mark)
                } catch {
                    await self.noteEnding(error, of: session)
                    throw error
                }
            }
        } catch {
            // 權杖被拒:主機不會執行這個請求。
            if mark.withdraw() || (error as? HostServiceError)?.requiresPairing == true { throw error }
            throw HostRequestOutcomeUnknown(cause: error)
        }
        return reply
    }

    /// 送出請求，主機服務的錯誤訊息原樣回傳(`.errorMessage`),由呼叫端依操作對應成自己的錯誤。
    func sendKeepingErrors(_ make: @Sendable (String) -> HostServiceProtocol.ClientMessage) async throws -> HostServiceProtocol.ServerMessage {
        try await sendKeepingSession(make).reply
    }

    /// 同 `sendKeepingErrors`,另外回傳帶回覆的連線(寫入握手狀態時用)。
    func sendKeepingSession(
        _ make: @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> (reply: HostServiceProtocol.ServerMessage, session: HostServiceSession) {
        let session = try await liveSession()
        do {
            return (try await session.request(make), session)
        } catch {
            noteEnding(error, of: session)
            throw error
        }
    }

    /// 目前不知道版本時讀一次清單;併發的呼叫共用同一次讀取。
    func readHerdrVersionOnce() async throws {
        herdrVersionCallers += 1
        if let herdrVersionRead { return try await herdrVersionRead.value }
        let reading = Task { _ = try await self.readSnapshot() }
        herdrVersionRead = reading
        defer { if herdrVersionRead == reading { herdrVersionRead = nil } }
        try await reading.value
    }

    /// 在這條連線送出請求(呼叫端先在連線上準備好，例如開好串流)。
    /// - Parameter herdrMethod: 換成這個訊息的 herdr method(錯誤依 method 解讀，見 `error(for:herdrMethod:)`)。
    func send(
        on session: HostServiceSession, _ make: @Sendable (String) -> HostServiceProtocol.ClientMessage, herdrMethod: String? = nil,
        onAccepted: (@Sendable () -> Void)? = nil
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply: HostServiceProtocol.ServerMessage
        do {
            reply = try await session.request(make, onAccepted: onAccepted)
        } catch {
            noteEnding(error, of: session)
            throw error
        }
        if case .errorMessage(let error) = reply { throw Self.error(for: error, herdrMethod: herdrMethod) }
        return reply
    }

    /// `workspace.create` 的 `invalid_message` 是資料夾不存在或不是絕對路徑(協定沒有專屬錯誤碼),換成 herdr 錯誤 `folder_not_found`。
    static func error(for message: HostServiceProtocol.ErrorMessage, herdrMethod: String?) -> any Error {
        // 0.12.0 起資料夾不存在回 `directory_not_found`;更舊的主機服務回 `invalid_message`。
        if herdrMethod == HerdrMethod.workspaceCreate.rawValue, message.code == .invalidMessage || message.code == .directoryNotFound {
            return HerdrError.herdr(code: "folder_not_found", message: message.message)
        }
        return error(for: message)
    }

    /// 心跳改用短間隔(聊天畫面可見時)。
    public func beginQuickDisconnectDetection() async {
        quickDetectionRequests += 1
        await session?.setHeartbeat(currentHeartbeat)
    }

    public func endQuickDisconnectDetection() async {
        quickDetectionRequests = max(0, quickDetectionRequests - 1)
        await session?.setHeartbeat(currentHeartbeat)
    }

    /// 現有的連線(沒有或已斷線就是 `nil`),不撥號:收尾類的操作(關閉對話)用,斷線時不該為了關閉再連一次。
    func existingSession() async -> HostServiceSession? {
        if let session, await session.isOpen { return session }
        return nil
    }

    func liveSession() async throws -> HostServiceSession {
        if retired { throw HostServiceError.connectionLost }
        if let session, await session.isOpen { return session }
        if let connecting { return try await connecting.value }
        guard let token = try await deviceToken() else { throw HostServiceError.notPaired }
        // 取權杖可能要等(SSH 換權杖):期間別的呼叫可能已經連上或在撥號。
        if let session, await session.isOpen { return session }
        if let connecting { return try await connecting.value }
        if let rejection, rejection.deviceToken == token { throw rejection.error }
        // 退避期間直接明確失敗(不停在「連線中」,也不立刻重撥互踢)。
        if let failure = redialBackoff.blockingError(at: clockNow()) { throw failure }
        let opening = Task { try await self.open(deviceToken: token) }
        connecting = opening
        defer { if connecting == opening { connecting = nil } }
        do {
            let opened = try await opening.value
            session = opened
            // 撥號期間開始或結束了快速偵測。
            await opened.setHeartbeat(currentHeartbeat)
            return opened
        } catch let error as HostServiceError where error.requiresPairing {
            rejection = RejectedToken(deviceToken: token, error: error)
            throw error
        }
    }

    /// 撥號並握手。握手有自己的期限，卡住的主機服務不會讓之後的操作一直等。
    private func open(deviceToken token: String) async throws -> HostServiceSession {
        dialCount += 1
        let dial = dialCount
        let clock = ContinuousClock()
        let start = clock.now
        // 撥號的事實只在 `DialReporter` 通報一次,備援事件、連線診斷與操作記錄都由它衍生(#1499)。
        let reporter = DialReporter(dial: dial, events: dialEvents, diagnostics: diagnostics, relay: relayDiagnostics, lastEndCode: lastEndCode)
        reporter.started()
        let attempt = dialEvents.begin(threshold: dialStallThreshold, sleep: sleep)
        defer { attempt?.stopTimer() }
        do {
            let opened = try await dialAndHandshake(deviceToken: token)
            let connectedAt = clock.now
            reporter.connected(attempt: attempt, elapsed: connectedAt - start)
            let backoff = redialBackoff
            let clockNow = self.clockNow
            await opened.observeEnd { reason in
                // 被別的連線取代(4000):這支 app 是被取代方,退避後才重撥(壽命夠長就從頭算)。
                let lifetime = clock.now - connectedAt
                let delay = opened.wasReplaced ? backoff.noteReplaced(at: clockNow(), lifetime: lifetime) : nil
                reporter.ended(reason: reason, lifetime: lifetime, replacedBackoff: delay)
            }
            if let relay = relayDiagnostics, hasOpenedBefore {
                // 上一條 session 結束後換了一條全新的(不是接回):聊天用游標、列表重新同步。
                relay.emit(RelayDiagnosticEvent("session_rebuilt", reason: lastEndCode.value ?? "unknown", fields: ["dial": dial]))
            }
            hasOpenedBefore = true
            return opened
        } catch {
            reporter.failed(error, attempt: attempt, elapsed: clock.now - start)
            throw error
        }
    }

    /// 開傳輸(SSH 橋接、WebSocket 升級、中繼握手)有整體期限(#1496):到期丟 `unreachable`、不等傳輸配合取消,晚到的連線一到就關。
    private static func openTransport(
        _ transport: any HostServiceTransport, token: String, deadline: Duration, sleep: @escaping Sleep
    ) async throws -> any WebSocketSession {
        let race = OpenRace()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<any WebSocketSession, any Error>) in
                guard race.begin(continuation) else { return }
                let opening = Task {
                    do {
                        let socket = try await transport.open(bearerToken: token)
                        if !race.resolve(.success(socket)) { await socket.close() }
                    } catch {
                        _ = race.resolve(.failure(error))
                    }
                }
                let timer = Task {
                    guard (try? await sleep(deadline)) != nil, !Task.isCancelled else { return }
                    _ = race.resolve(.failure(HostServiceError.unreachable))
                }
                race.track([opening, timer])
            }
        } onCancel: {
            _ = race.resolve(.failure(CancellationError()))
        }
    }

    private func dialAndHandshake(deviceToken token: String) async throws -> HostServiceSession {
        let socket = try await Self.openTransport(transport, token: token, deadline: dialDeadline, sleep: sleep)
        if Task.isCancelled {
            await socket.close()
            throw CancellationError()
        }
        let opened = HostServiceSession(socket: socket, deviceToken: token, heartbeat: currentHeartbeat, sleep: sleep)
        if relayDiagnostics != nil { await opened.enableRequestDiagnostics() }
        await opened.start()
        let welcomeStart = clockNow()
        let (appVersion, deviceName) = (appVersion, deviceName)
        let challenge = HostIdentityVerifier.makeChallenge()
        let reply: HostServiceProtocol.ServerMessage
        do {
            reply = try await withDeadline(welcomeTimeout) {
                try await opened.request {
                    .hello(.init(
                        requestId: $0, protocolVersion: HostServiceProtocol.version, appVersion: appVersion, challenge: challenge,
                        acceptsHerdrState: true, acceptsAgentSources: true, acceptsAgentSourceControls: true,
                        acceptsAgentMessages: true, deviceName: deviceName))
                }
            }
        } catch HerdrError.deadlineExceeded {
            // 連上了、主機服務卻沒回 welcome(#1211):記下、拆掉連線,連續發生時退避(上層照既有的重試重建)。
            let waited = (clockNow() - welcomeStart).milliseconds
            let count = redialBackoff.noteWelcomeTimeout(at: clockNow())
            relayDiagnostics?.emit(RelayDiagnosticEvent("welcome_timeout", value: waited, fields: ["consecutive": count]))
            Task { await opened.close() }
            throw HostServiceError.unreachable
        } catch {
            await opened.close()
            throw error
        }
        switch reply {
        case .welcome(let welcome):
            do {
                try identityPinning.check(identity: welcome.hostIdentity, challenge: challenge)
            } catch {
                await opened.close()
                throw error
            }
            self.welcome = welcome
            handshakeSession = opened
            herdrUnreadiness = HerdrUnreadiness(welcome.herdrState)
            // 握手時 herdr 沒好的話 `welcome.herdr` 是空值,不可當版本用。
            herdrServerVersion = nil
            hasListedHerdr = false
            if herdrUnreadiness == nil { noteHerdrServer(welcome.herdr) }
            redialBackoff.noteWelcome()
            relayDiagnostics?.emit(RelayDiagnosticEvent("welcome_ok", value: (clockNow() - welcomeStart).milliseconds))
            return opened
        case .errorMessage(let error):
            await opened.close()
            throw Self.error(for: error)
        default:
            await opened.close()
            throw HostServiceError.unexpectedResponse
        }
    }

    /// 連線結束：權杖被拒就記下(之後同一個權杖不再撥號)。
    func noteEnding(_ error: any Error, of ended: HostServiceSession) {
        if let rejected = error as? HostServiceError, rejected.requiresPairing {
            rejection = RejectedToken(deviceToken: ended.deviceToken, error: rejected)
        }
        if session === ended, !(error is CancellationError) { session = nil }
    }

    /// 主機服務的錯誤訊息換成 app 的錯誤。herdr 自己的錯誤保留 herdr 的碼與原文。
    static func error(for message: HostServiceProtocol.ErrorMessage) -> any Error {
        switch message.code {
        case .deviceTokenInvalid: HostServiceError.deviceTokenInvalid
        case .deviceTokenRevoked: HostServiceError.deviceTokenRevoked
        case .protocolVersionUnsupported: HostServiceError.protocolVersionUnsupported(supported: message.supportedProtocolVersions ?? [])
        case .herdrUnavailable: HostServiceError.herdrUnavailable(HerdrUnreadiness(message.herdrState) ?? .undetermined)
        case .herdrCapabilityMissing: HostServiceError.herdrCapabilityMissing
        case .herdrError: HerdrError.herdr(code: message.herdrCode ?? "herdr_error", message: message.message)
        case .readOnlyDevice: HostServiceError.readOnlyDevice
        // 登入 Shell(purrdr.host#208)。
        case .shellLimitReached: LoginShellError.limitReached
        case .shellNotFound: LoginShellError.notFound
        case .pairingCodeInvalid: HostServiceError.pairingCodeInvalid
        case .pairingCodeExpired: HostServiceError.pairingCodeExpired
        case .transcriptAbsent: TranscriptReadError.absent
        case .transcriptUnreadable: TranscriptReadError.unreadable
        case .transcriptAmbiguous: TranscriptReadError.ambiguous
        case .transcriptCompressed: TranscriptReadError.compressed
        case .transcriptTooLarge: TranscriptReadError.tooLarge
        case .transcriptNotAllowed: TranscriptReadError.invalidReference
        case .transcriptUnsupported: HostServiceError.unsupported("transcript")
        case .fileChanged: HostFileFetchError.changed
        case .uploadTooLarge: HostUploadError.tooLarge
        case .deviceUnknown: HostServiceError.deviceUnknown
        // 只回覆 `push.*`,由 `HostServicePushPluginInstaller` 依操作直接對應。
        case .pushPluginFailed, .pushNotPaired, .pushSendFailed, .invalidMessage, .handshakeRequired, .internalError: HostServiceError.unexpectedResponse
        case .hostServiceNotInstalled: HostServiceManagementError.notInstalledCopy
        case .updateInProgress: HostServiceManagementError.updateInProgress
        case .updateFailed: HostServiceManagementError.updateFailed(message.message)
        case .paneChanged: HostServiceError.paneChanged
        // 變更頁(#310):Agent 已換資料夾或結束、工作目錄不在 git repo 裡。
        case .cwdNotAllowed: GitChangesError.cwdNotAllowed
        case .notGitRepository: GitChangesError.notGitRepository
        // Send When Done 佇列(#305)。
        case .queueItemUnknown: HostServiceError.queueItemUnknown
        // 用量與資料夾瀏覽(0.12.0):`HTTPSHostUsage.swift` 依操作直接對應;其他操作收到就是看不懂。
        case .codexNotFound, .codexNotSignedIn, .codexFailed, .claudeNotFound, .claudeSettingsNotJson, .hostWriteFailed,
            .directoryNotFound, .directoryNotAllowed, .directoryUnreadable: HostServiceError.unexpectedResponse
        // app 不再排入 Send When Done 佇列(#1718),收不到「佇列滿了」。
        case .queueFull: HostServiceError.unexpectedResponse
        // 0.18 新增、這個版本還沒對應操作的碼:當成讀不懂的回應。
        case .claudeCliNotFound, .claudeNotSignedIn, .claudeUsageFailed, .antigravityNotFound, .antigravitySettingsNotJson, .antigravityUnsupported,
            .agentRequestUnknown, .agentRequestTerminalOnly:
            HostServiceError.unexpectedResponse
        // 帶送出識別碼的請求在主機服務重啟前沒做完(#892):以 herdr 錯誤的形式交給送出規則(`PromptDelivery` 換成「主機重啟」),
        // 其他操作照 herdr 拒絕顯示原文。
        case .requestInterrupted: HerdrError.herdr(code: HerdrError.requestInterruptedCode, message: message.message)
        // Codex 啟動器只剩背景清除(#1484),錯誤碼都被靜默吞掉:當成讀不懂的回應。
        case .codexLauncherExists, .codexLauncherUnsupported: HostServiceError.unexpectedResponse
        // 啟動 Agent(#795):清單外的參數、主機關閉了略過權限。
        case .agentArgumentNotAllowed: HostServiceError.agentArgumentNotAllowed
        case .valueNotOffered: HostServiceError.launchValueNotOffered
        case .launchOptionsUnsupported: HostServiceError.launchOptionsUnsupported
        case .bypassPermissionsDisabled: HostServiceError.bypassPermissionsDisabled
        // You Should Know(#783):`HostServiceYouShouldKnow` 直接用;其他操作收到就是看不懂。
        case .youShouldKnowInvalidStore: YouShouldKnowError.invalidStore
        case .youShouldKnowConflict: YouShouldKnowError.conflict
        case .youShouldKnowNotFound: YouShouldKnowError.storeNotFound
        case .youShouldKnowNoteChanged: YouShouldKnowError.noteChanged
        // Agent 整合的訊息 app 不再送(#1487,改走啟用 Agent):收到只當讀不懂的回應。
        case .agentIntegrationHerdrNotFound, .agentIntegrationHerdrTooOld, .agentIntegrationAgentNotFound, .agentIntegrationUnsupported,
            .agentIntegrationPermissionDenied, .agentIntegrationFailed: HostServiceError.unexpectedResponse
        // 較新的主機服務才有的碼:保留主機的原文，不丟掉。0.58.0 協定新增、app 還沒對應操作的碼(裝置核准)
        // 照同步前讀成 `unrecognized` 的方式處理;待核准有專屬錯誤。
        case .devicePendingApproval: HostServiceError.devicePendingApproval
        // 主機檔案管理(files.*,#1131):`HTTPSHostFileManagement` 的 `filesSend` 直接對應成 `HostFileManagementError`;其他操作收到就是看不懂。
        case .filesOutOfScope, .filesNotFound, .filesAlreadyExists, .filesVersionMismatch, .filesTooLarge, .filesNotUtf8,
            .filesPermissionDenied, .filesNotFile, .filesNotDirectory, .filesUnsupported, .filesDiskFull, .filesInUse, .filesKindMismatch, .filesProtected,
            .codexPaneTitleConfigNotFound, .codexPaneTitleConfigUnsafe, .codexPaneTitlePermissionDenied, .codexPaneTitleFailed: HostServiceError.unexpectedResponse
        case .agentSourceUnavailable: HostServiceError.agentSourceUnavailable(message: message.message)
        // 保留主機的碼:送出與停止據此知道主機什麼都沒做。
        case .agentActionUnsupported, .agentActionRefused: HerdrError.herdr(code: message.code.rawValue, message: message.message)
        case .agentRequestChanged: AgentRequestError.changed
        case .unrecognized, .deviceApprovalClosed, .deviceApprovalCodeMismatch: HerdrError.herdr(code: message.herdrCode ?? "unrecognized", message: message.message)
        }
    }

    /// 整段操作(含撥號、握手)的期限,不等卡住的撥號配合取消:到期立刻丟 `HostCommandError.deadlineExceeded`(#989)。
    /// 與 `withDeadline` 不同:`withDeadline` 只管撥號之後的請求,而且到期後還等操作結束。
    func withinDeadline<Value: Sendable>(
        _ deadline: Duration, _ operation: @escaping @Sendable (HTTPSHostConnection) async throws -> Value
    ) async throws -> Value {
        try await HostCommandDeadline.run(deadline, includesOpening: true, sleep: sleep) { try await operation(self) }
    }

    /// 期限到丟 `HerdrError.deadlineExceeded`;外層取消丟 `CancellationError`。
    /// 操作在期限到或取消之後仍拿到結果時回傳結果：主機可能已為它開了串流，交給呼叫端收尾而不是丟掉。
    func withDeadline<Value: Sendable>(
        _ deadline: Duration, _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let outcome = await withTaskGroup(of: DeadlineRace<Value>.self) { group -> Result<Value, any Error> in
            group.addTask {
                do {
                    return .finished(.success(try await operation()))
                } catch {
                    return .finished(.failure(error))
                }
            }
            group.addTask { [sleep] in
                try? await sleep(deadline)
                return .timerEnded
            }
            let first = await group.next()
            group.cancelAll()
            if case .finished(let result) = first { return result }
            while let race = await group.next() {
                if case .finished(.success(let value)) = race { return .success(value) }
            }
            return .failure(Task.isCancelled ? CancellationError() : HerdrError.deadlineExceeded)
        }
        if let relayDiagnostics, case .failure(let error) = outcome, case HerdrError.deadlineExceeded = error, let session {
            // 請求逾時(只記):請求種類、距上次收到資料與距連線建立多久。
            let snapshot = await session.timeoutSnapshot()
            var fields = ["since_open_ms": snapshot.sinceOpenMs, "pending": snapshot.pending, "deadline_ms": Int(deadline.components.seconds * 1000 + deadline.components.attoseconds / 1_000_000_000_000_000)]
            if let idle = snapshot.sinceInboundMs { fields["since_frame_ms"] = idle }
            relayDiagnostics.emit(RelayDiagnosticEvent("request_timeout", reason: snapshot.kind ?? "unknown", value: snapshot.sinceInboundMs, fields: fields))
        }
        return try outcome.get()
    }
}

/// `withDeadline` 裡先結束的一方。
private enum DeadlineRace<Value: Sendable>: Sendable {
    case finished(Result<Value, any Error>)
    /// 期限到或外層取消。
    case timerEnded
}

/// Pane 終端機的輸入以主機服務協定送出;不等回應(主機服務不回應輸入)。
struct HostServiceTerminalTransport: PaneTerminalTransport {
    let session: HostServiceSession
    let streamID: String
    /// 開串流時的 target:重播要帶同一個(pane id 與 terminal id 在主機是各自的 model)。
    let target: String
    /// `welcome.features` 有 `terminal_replay`(#902)。
    let supportsReplay: Bool
    /// 我方是否已要求 release(舊版主機不帶結束原因碼時,用它判斷這次關閉是我方造成的)。
    let releaseMark: TerminalReleaseMark

    /// 重播:分塊 index 要從 0 連續、數量與結束標記一致,否則視為不完整丟錯誤(不拿一半的內容去畫)。
    func replay() async throws -> TerminalReplay? {
        guard supportsReplay else { return nil }
        let target = target
        let replies = try await session.requestReplies { .paneTerminalReplay(.init(requestId: $0, target: target)) }
        var bytes = Data()
        var chunks = 0
        for try await message in replies {
            switch message {
            case .paneTerminalReplayChunk(let chunk):
                guard chunk.index == chunks, let decoded = Data(base64Encoded: chunk.bytes) else { throw HostServiceError.unexpectedResponse }
                bytes.append(decoded)
                chunks += 1
            case .paneTerminalReplayEnd(let end):
                guard end.chunks == chunks else { throw HostServiceError.unexpectedResponse }
                return TerminalReplay(columns: end.width, rows: end.height, bytes: bytes)
            case .errorMessage(let error):
                throw HTTPSHostConnection.error(for: error)
            default:
                continue
            }
        }
        throw HostServiceError.unexpectedResponse
    }

    func send(_ input: TerminalInput) async throws {
        let message: HostServiceProtocol.ClientMessage
        switch input {
        case .bytes(let data):
            message = .paneTerminalInput(.init(streamId: streamID, bytes: data.base64EncodedString()))
        case .resize(let columns, let rows):
            message = .paneTerminalResize(.init(streamId: streamID, columns: columns, rows: rows))
        case .scroll(let direction, let lines, let column, let row, let source):
            // wheel 不帶 source(協定預設),舊版主機服務收到的訊息不變。
            message = .paneTerminalScroll(.init(
                streamId: streamID, direction: direction == .up ? .up : .down, lines: lines, column: column, row: row,
                source: source == .pageKey ? .pageKey : nil))
        case .release:
            return await release()
        }
        try await session.post(message)
    }

    /// control 等同 release;主機服務結束子行程後送 `pane.terminal.closed`。
    func release() async {
        await releaseMark.release { try await session.post(.paneTerminalClose(.init(streamId: streamID))) }
    }
}

/// 這條 Pane 終端機串流是否已由我方要求 release。
/// 舊版主機(沒宣告 `pane_terminal_close_codes`)關閉時不帶原因碼,但「我方 release 之後的關閉」是 app 自己知道的事實,不必比對主機的文字。
package final class TerminalReleaseMark: Sendable {
    private let requested = Mutex<Bool>(false)
    package init() {}
    package var isRequested: Bool { requested.withLock { $0 } }

    /// 先標記再送(送出後主機的關閉可能比這個函式返回更早到);送不出去就清掉,沒送出去的 release 不算數。
    package func release(post: () async throws -> Void) async {
        requested.withLock { $0 = true }
        do { try await post() } catch { requested.withLock { $0 = false } }
    }
}

/// 主機服務的串流訊息換成 Pane 終端機事件(與 SSH 路線解出的相同)。
enum PaneTerminalStreamEvent {
    static func make(
        _ message: HostServiceProtocol.ServerMessage, hostAdvertisesCodes: Bool?, releaseRequested: Bool
    ) -> PaneTerminalEvent? {
        switch message {
        case .paneTerminalFrame(let frame):
            guard let bytes = Data(base64Encoded: frame.bytes), frame.seq > 0 else { return nil }
            return .frame(TerminalFrame(seq: UInt64(frame.seq), columns: frame.width, rows: frame.height, full: frame.full, bytes: bytes))
        case .paneTerminalClosed(let closed):
            let closing = PaneTerminalEvent.closing(
                code: closed.code, hostAdvertisesCodes: hostAdvertisesCodes, releaseRequested: releaseRequested)
            switch closed.ending {
            case .closed: return closing
            case .disconnected: return .disconnected
            case .failed:
                let failure = TerminalFailureReason(code: closed.code, hostAdvertisesCodes: hostAdvertisesCodes)
                return .failed(failure, exitCode: Int32(clamping: closed.exitCode ?? 1), message: closed.message ?? "")
            // 不認得的結束原因:終端機已經結束，當成關閉。
            case .unrecognized: return closing
            }
        default:
            return nil
        }
    }
}

/// 可事後接上的耗時出口(閉包放在 class 的 `let`,見 `TrafficSink` 的說明)。
final class TimingSinkHolder: Sendable {
    private final class Box: Sendable {
        let sink: OperationTimingSink
        init(_ sink: @escaping OperationTimingSink) { self.sink = sink }
    }

    private let box = Mutex<Box?>(nil)

    func attach(_ sink: OperationTimingSink?) {
        let new = sink.map(Box.init)
        box.withLock { $0 = new }
    }

    var current: OperationTimingSink? { box.withLock { $0 }?.sink }
}


extension Duration {
    var milliseconds: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
}

/// 重建的退避(#1211、#1219):連續被取代(4000)或連上後等不到 welcome 時,下一次撥號要等一段時間;
/// 期間的撥號直接失敗(明確的錯誤,不停在「連線中」)。退避 5 秒起倍增、上限 60 秒;成功收到 welcome 或使用者重撥(`disconnect`)歸零。
final class RedialBackoff: Sendable {
    static let base: Duration = .seconds(5)
    static let ceiling: Duration = .seconds(60)
    /// 連線活超過這麼久才被取代,視為新的一輪(不累計)。
    static let healthyLifetime: Duration = .seconds(60)

    private struct State {
        var replaced = 0
        var welcomeTimeouts = 0
        var blockedUntil: ContinuousClock.Instant?
        var error: HostServiceError = .unreachable
    }

    private let state = Mutex(State())

    static func delay(step: Int) -> Duration { min(base * (1 << min(max(step - 1, 0), 4)), ceiling) }

    /// 被取代:回這次的退避長度。
    func noteReplaced(at now: ContinuousClock.Instant, lifetime: Duration) -> Duration {
        state.withLock { state in
            state.replaced = lifetime >= Self.healthyLifetime ? 1 : state.replaced + 1
            let wait = Self.delay(step: state.replaced)
            state.blockedUntil = now.advanced(by: wait)
            state.error = .connectionLost
            return wait
        }
    }

    /// 連上後等不到 welcome:第一次立刻可重撥,之後退避。回連續次數。
    func noteWelcomeTimeout(at now: ContinuousClock.Instant) -> Int {
        state.withLock { state in
            state.welcomeTimeouts += 1
            if state.welcomeTimeouts >= 2 {
                state.blockedUntil = now.advanced(by: Self.delay(step: state.welcomeTimeouts - 1))
                state.error = .unreachable
            }
            return state.welcomeTimeouts
        }
    }

    func noteWelcome() { reset() }
    func reset() { state.withLock { $0 = State() } }

    func blockingError(at now: ContinuousClock.Instant) -> HostServiceError? {
        state.withLock { state in
            guard let until = state.blockedUntil, now < until else { return nil }
            return state.error
        }
    }
}

/// 撥號事件的出口(#1496):每次撥號恰好一個結果、期間最多一個 `dialStalled`,`retire()` 之後什麼都不送。
///
/// 鎖內只決定與排隊,**出鎖才呼叫 sink**(sink 重入、或在 sink 裡再觸發事件都不會死鎖);
/// 排隊順序就是事件順序,由先搶到送出權的那一方依序送完。
final class DialEventSink: Sendable {
    private struct State {
        var sink: (@Sendable (DialEvent) -> Void)?
        var closed = false
        var queue: [DialEvent] = []
        var draining = false
    }

    private let state = Mutex(State())

    func attach(_ sink: (@Sendable (DialEvent) -> Void)?) { state.withLock { $0.sink = sink } }
    func close() { state.withLock { $0.closed = true } }

    func send(_ event: DialEvent) {
        enqueue(event)
        drain()
    }

    /// 只排隊(可在呼叫端自己的鎖內呼叫,不會呼叫 sink)。
    fileprivate func enqueue(_ event: DialEvent) {
        state.withLock { state in
            if !state.closed, state.sink != nil { state.queue.append(event) }
        }
    }

    /// 依序送出已排隊的事件;已有別人在送就交給他。
    fileprivate func drain() {
        let claimed = state.withLock { state -> Bool in
            guard !state.draining, !state.queue.isEmpty else { return false }
            state.draining = true
            return true
        }
        guard claimed else { return }
        while true {
            let next = state.withLock { state -> (DialEvent, (@Sendable (DialEvent) -> Void)?)? in
                guard !state.queue.isEmpty else {
                    state.draining = false
                    return nil
                }
                return (state.queue.removeFirst(), state.closed ? nil : state.sink)
            }
            guard let (event, sink) = next else { return }
            sink?(event)
        }
    }

    /// 開始一次撥號;沒接事件出口時回 `nil`(不排計時)。
    func begin(threshold: Duration, sleep: @escaping Sleep) -> Attempt? {
        guard state.withLock({ $0.sink != nil }) else { return nil }
        let attempt = Attempt(owner: self)
        attempt.startTimer(threshold: threshold, sleep: sleep)
        return attempt
    }

    final class Attempt: Sendable {
        private struct Progress {
            var finished = false
            var stalled = false
            var timer: Task<Void, Never>?
        }

        private let owner: DialEventSink
        private let progress = Mutex(Progress())

        init(owner: DialEventSink) { self.owner = owner }

        func startTimer(threshold: Duration, sleep: @escaping Sleep) {
            let timer = Task { [self] in
                guard (try? await sleep(threshold)) != nil else { return }
                // 決定與排隊在鎖內(結果與 `dialStalled` 的先後固定:卡住一定在結果之前),送出在鎖外。
                let fire = progress.withLock { progress -> Bool in
                    guard !progress.finished, !progress.stalled else { return false }
                    progress.stalled = true
                    owner.enqueue(.dialStalled)
                    return true
                }
                if fire { owner.drain() }
            }
            progress.withLock { $0.timer = timer }
        }

        /// 這次撥號的結果;`nil` 表示被取消、不送事件。結果之後不再送 `dialStalled`。
        func finish(_ result: DialEvent?) {
            let first = progress.withLock { progress -> Bool in
                guard !progress.finished else { return false }
                progress.finished = true
                if let result { owner.enqueue(result) }
                return true
            }
            if first { owner.drain() }
        }

        func stopTimer() {
            progress.withLock {
                $0.finished = true
                $0.timer?.cancel()
            }
        }
    }
}


/// `openTransport` 的賽跑:開好、期限到、取消三者誰先到就用誰的結果,只決定一次;決定後兩邊的 task 都取消。
private final class OpenRace: Sendable {
    private struct State {
        var continuation: CheckedContinuation<any WebSocketSession, any Error>?
        var decided: Result<any WebSocketSession, any Error>?
        var tasks: [Task<Void, Never>] = []
    }

    private let state = Mutex(State())

    /// 登記等待的 continuation;取消已經先到就立刻回結果(回 `false`)。
    func begin(_ continuation: CheckedContinuation<any WebSocketSession, any Error>) -> Bool {
        let early = state.withLock { state -> Result<any WebSocketSession, any Error>? in
            if let decided = state.decided { return decided }
            state.continuation = continuation
            return nil
        }
        guard let early else { return true }
        continuation.resume(with: early)
        return false
    }

    func track(_ tasks: [Task<Void, Never>]) {
        let cancelNow = state.withLock { state -> Bool in
            state.tasks = tasks
            return state.decided != nil
        }
        if cancelNow { tasks.forEach { $0.cancel() } }
    }

    /// 第一個決定的算數,回 `true`;之後的回 `false`(晚到的連線由呼叫端關掉)。
    func resolve(_ result: Result<any WebSocketSession, any Error>) -> Bool {
        let (won, continuation, tasks) = state.withLock { state -> (Bool, CheckedContinuation<any WebSocketSession, any Error>?, [Task<Void, Never>]) in
            guard state.decided == nil else { return (false, nil, []) }
            state.decided = result
            defer { state.continuation = nil }
            return (true, state.continuation, state.tasks)
        }
        guard won else { return false }
        tasks.forEach { $0.cancel() }
        continuation?.resume(with: result)
        return true
    }
}
