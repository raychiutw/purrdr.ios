import Crypto
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import PurrdrCore
import PurrdrTestSupport
import Synchronization

/// 假的主機服務：本機 127.0.0.1 隨機埠上的 HTTP + WebSocket 伺服器，照協定(`vendor/purrdr-host/protocol/host-service.schema.json`)回應。
///
/// 行為仿照真正的主機服務(raychiutw/purrdr.host 的 `host-service/`):先完成 WebSocket 升級再驗證 `Authorization: Bearer`,
/// 權杖無效或已撤銷時送 `error` 後以 close code 4401 關閉;每個訊息都重新驗證(`revoke(_:)` 立即生效)。
/// 回應內容來自 `vendor/purrdr-host/protocol/examples/`(兩端共用的範例，從 purrdr.host 同步)。
final class FakeHostService: Sendable {
    /// 預設回報的主機服務版本:要不低於 app 要求的最低版本(`HostServiceRequirement.minimumVersion`),否則 HTTPS 功能一律被擋。
    static let currentVersion = "0.29.1"

    /// `agents.list` 的回應方式。
    enum AgentsReply: Sendable {
        /// `server.agents-list-result.json` 的內容。
        case example
        /// 舊版主機服務(0.17.0 以前):範例內容去掉 `tabs`、`panes`、`layouts`。
        case withoutTabs
        /// 範例內容，但換掉某些 Pane 的狀態(pane id → 狀態)。
        case statuses([String: String])
        /// 錯誤訊息(`code` 是協定的錯誤碼)。
        case error(code: String, message: String = "failed", herdrCode: String? = nil)
        /// 一直不回應。
        case silent
    }

    /// `pane.terminal.open` 的回應方式(仿照主機服務轉接 `herdr terminal session control`)。
    enum PaneTerminalReply: Sendable {
        /// 回放 `session-control/<錄製檔>` 的 stdout:frame 依序轉成 `pane.terminal.frame`;
        /// 錄製檔最後是 `detached` 時等 app 送 `pane.terminal.close` 才結束，沒有 `terminal.closed` 時以 disconnected 結束。
        case replay(String)
        /// herdr 沒跑起來。
        case failed(exitCode: Int, message: String)
    }

    /// `events.subscribe` 的回應方式。
    enum SubscribeReply: Sendable {
        /// 接受，之後用 `pushEvent` 推事件。
        case accept
        /// 接受但不回應結果(結果還在路上時呼叫端放棄)。
        case acceptWithoutReply
        case error(code: String, message: String = "failed", herdrCode: String? = nil)
    }

    struct Log: Sendable {
        /// WebSocket 連線數。
        var connections = 0
        /// 每條 WebSocket 連線的 `Authorization` 標頭。
        var authorizations: [String?] = []
        /// 收到的 WebSocket 訊息(JSON 文字)。
        var messages: [String] = []
        /// `POST /v1/pair` 的本文。
        var pairRequests: [Data] = []
        /// `POST /v1/revoke` 的 `Authorization` 標頭。
        var revokeAuthorizations: [String?] = []
        /// 收到的 WebSocket ping 數。
        var pings = 0
        /// 送給 app 的 WebSocket 文字訊息(回應與推送)。
        var sent: [String] = []
        /// 收滿而存成正式檔的上傳內容。
        var storedUploads: [Data] = []
    }

    struct Settings: Sendable {
        var validTokens: Set<String> = ["token-ok"]
        var revokedTokens: Set<String> = []
        var readOnlyTokens: Set<String> = []
        var supportedProtocolVersions: [Int] = [HostServiceProtocol.version]
        var agentsReply: AgentsReply = .example
        var paneTerminalReply: PaneTerminalReply = .replay("01-handshake-echo-release.stdout.ndjson")
        /// `pane.terminal.replay` 的回應(#902):每個元素是一個分塊的原始 bytes;`nil` 是主機沒有這個 Pane 的 model(回 `invalid_message`)。
        var terminalReplayChunks: [Data]?
        /// 非 `nil` 時分塊的 index 用這組(模擬缺號、重複、亂序);`nil` 是 0 起連續。
        var terminalReplayIndexes: [Int]?
        /// 非 `nil` 時 `pane.terminal.replay.end` 宣稱的分塊數(模擬少送);`nil` 是實際數量。
        var terminalReplayDeclaredChunks: Int?
        /// 登入 Shell(`shell.*`,purrdr.host#208):開成功時給的 `shell_id`。
        var shellID = "sh1"
        /// `shell.attach` 的重播分塊;`shell.attach` 只認得 `shellID`,其他回 `shell_not_found`。
        var shellReplayChunks: [Data] = []
        /// 非 `nil` 時 `shell.open` 以這個錯誤碼失敗(例如 `shell_limit_reached`;唯讀裝置一律 `read_only_device`)。
        var shellOpenErrorCode: String?
        var subscribeReply: SubscribeReply = .accept
        /// `false` 時不回 pong(模擬卡住的連線)。
        var answersPings = true
        /// `true` 時不回 `hello`(模擬連上後主機服務沒有 welcome,#1211)。
        var mutesHello = false
        /// 這個配對碼換得 `pairedToken`。
        var pairingCode = "K7QM-2XPA"
        var expiredPairingCode = "OLD0-CODE"
        var pairedToken = "token-paired"
        /// 對話紀錄訊息(`transcript.*`)的回應：訊息種類 → JSON 物件(不含 `request_id`;請求帶 `stream_id` 時換上請求的)。
        var transcriptReplies: [String: String] = [:]
        /// 依序先回的對話紀錄回應(用完改回 `transcriptReplies`):訊息種類 → JSON 物件(不含 `request_id`)。
        var queuedTranscriptReplies: [String: [String]] = [:]
        /// 照主機服務的規則：`transcript.window`／`transcript.follow` 只接受這條連線 `transcript.locate` 過的路徑，
        /// 否則回 `transcript_not_allowed`(重新連線後要重新定位)。
        var enforcesLocatedPaths = false
        /// 主機取檔訊息(`file.stat`／`file.read`)的回應：訊息種類 → 依序回的 JSON 物件(不含 `request_id`)。
        var fileReplies: [String: [String]] = [:]
        /// 已配對裝置訊息(`devices.list`／`devices.revoke`)的回應：訊息種類 → 依序回的 JSON 物件(不含 `request_id`)。
        var deviceReplies: [String: [String]] = [:]
        /// git 讀取訊息(`git.status`／`git.diff`,#310)的回應：訊息種類 → 依序回的 JSON 物件(不含 `request_id`)。
        var gitReplies: [String: [String]] = [:]
        /// 用量與資料夾瀏覽訊息(`usage.*`、`claude_usage.*`、`directory.list`,0.12.0;另含 `claude_hooks.*`)依序回的 JSON 物件(不含 `request_id`):
        /// 訊息種類 → 回應;沒設定時回同名的範例檔(`server.<種類>-result.json`)。
        var usageReplies: [String: [String]] = [:]
        /// `welcome` 的 `home_directory`;`nil` 是範例的值。
        var homeDirectory: String?
        /// `agent.prompt` 成功時回報的 `delivery`。
        var promptDelivery: String?
        /// `agent.prompt` 成功時回報的 `submit_confirmed`(0.17.0;`nil` 是不回,像舊版主機服務)。
        var promptSubmitConfirmed: Bool?
        /// `agent.prompt` 成功時回報的 `enter_sent`(0.17.0;`nil` 是不回)。
        var promptEnterSent: Bool?
        /// 有值時 `agent.prompt` 以 `herdr_error` 失敗，帶這個 herdr 錯誤碼。
        var promptHerdrError: String?
        /// `welcome` 回報的主機服務版本;`nil` 是 `currentVersion`。
        var hostServiceVersion: String?
        /// `welcome` 回報的 `host_id`;`nil` 是不帶(範例沒有,像舊版主機)。
        var hostID: String?
        /// `welcome` 回報的 `features`;`nil` 是範例的值(沒有)。
        var features: [String]?
        /// `pane.terminal.closed` 帶不帶 `code`(`false` 扮演沒有 `pane_terminal_close_codes` 的舊版主機)。
        var sendsCloseCodes = true
        /// 有值時 `welcome` 帶 `host_identity`(purrdr.ios#903),簽 `hello.challenge`;`nil` 是不帶(像舊版主機)。
        var identityKey: Curve25519.Signing.PrivateKey?
        /// 為 true 時簽章被竄改(模擬冒充)。
        var tamperIdentitySignature = false
        /// `workspace.create` 以 `invalid_message` 拒絕的資料夾(主機上不存在)。
        var missingFolders: Set<String> = []
        /// 結構操作(`workspace.*`、`worktree.create`、`agent.start`)以 `herdr_error` 失敗：訊息種類 → herdr 錯誤碼。
        var structureHerdrErrors: [String: String] = [:]
        /// 有值時 `agent.start` 以這個錯誤碼失敗(例如 `agent_argument_not_allowed`、`bypass_permissions_disabled`、`transcript_absent`)。
        var agentStartErrorCode: String?
        /// `agent.start.result` 的 `launch_pending`(0.15.0 起;更舊的版本不帶這個欄位)。
        var agentLaunchPending = false
        /// `host_service.status` 回的範例檔(#290)。
        var hostServiceStatusExample = "server.host-service-status-result.json"
        /// 有值時 `host_service.status` 改回這個 JSON 物件(不含 `request_id`)。
        var hostServiceStatusReply: String?
        /// `host_service.update` 回的範例檔。
        var hostServiceUpdateExample = "server.host-service-update-result.json"
        /// 有值時 `host_service.update` 改回這個 JSON 物件(不含 `request_id`)。
        var hostServiceUpdateReply: String?
        /// 有值時 `host_service.*` 以這個錯誤碼失敗。
        var hostServiceErrorCode: String?
        /// 有值時 `push.install` 安裝外掛失敗(`push_plugin_failed`,帶這個訊息);配對回到安裝前。
        var pushInstallFailure: String?
        /// 有值時 `push.status` 以 `push_plugin_failed` 失敗(herdr plugin list 失敗)。
        var pushStatusFailure: String?
        /// 有值時 `push.remove` 移除外掛失敗(`push_plugin_failed`);配對已移除。
        var pushRemoveFailure: String?
        /// 有值時 `push.test` 以 `push_send_failed` 失敗(帶這個訊息,後台的錯誤碼或 `http <狀態碼>`)。
        var pushTestFailure: String?
        /// `false` 時這支裝置沒有推播配對,`push.test` 回 `push_not_paired`;預設已配對。
        var pushTestPaired = true
        /// 上傳收滿時回報的路徑;`nil` 時是 `/Users/demo/.purrdr/uploads/<主機產生的名稱>[.<副檔名>]`。
        var uploadedPath: String?
        /// 有值時 `file.upload.start` 以這個錯誤碼失敗。
        var uploadStartError: String?
        /// `pane.read` 的畫面(#303):pane id → 畫面文字(`format` 是 `text` 或沒帶時);沒有的 pane 以 herdr 的 `pane_not_found` 失敗。
        var paneScreens: [String: String] = [:]
        /// `pane.read` 帶 `format: ansi` 時的畫面：pane id → 含 ANSI 的文字;沒有時回 `paneScreens` 的。
        var ansiPaneScreens: [String: String] = [:]
        /// 送出前比對(#304)用的 pane → Agent session id;預設同 `server.agents-list-result.json`。
        /// 送出訊息帶 `expected_session`／`expected_screen` 時照主機服務的規則比對，不符回 `pane_changed`、不送。
        var paneSessions: [String: String] = ["w1:p6": "00000000-0000-0000-0000-000000000001"]
        /// 有值時 `POST /v1/revoke` 回 307 導向這個網址(#574)。
        var revokeRedirectLocation: String?
        /// 有值時配對與揭露回 307 導向這個網址。
        var pairRedirectLocation: String?
        /// 有值時 WebSocket 握手(`GET /v1/ws`)不升級，回 307 導向這個網址(#574)。
        var webSocketRedirectLocation: String?
    }

    /// 進行中的上傳(仿照主機服務的 `PendingUpload`)。
    private struct PendingUpload {
        var size: Int
        var fileExtension: String?
        var received = Data()
    }

    /// 主機上的推播外掛與配對(`push.*`,規則同主機服務：最後一支裝置移除時才移除 Purrdr 裝的外掛)。
    struct PushHost: Sendable {
        /// 裝置 id → 配對的靜音清單。
        var pairings: [String: [String]] = [:]
        /// 開了「通知帶內容」的裝置(`include_preview`,#961)。
        var previews: Set<String> = []
        /// 關掉「shell 指令完成」推播的裝置(`notify_shell_done: false`,purrdr.host#246;預設開)。
        var shellDoneOff: Set<String> = []
        /// 裝置 id → 配對密鑰的雜湊(`push.status.result.key_hash`,#955;只有 `push.install` 帶合格密鑰才有)。
        var keyHashes: [String: String] = [:]
        var pluginInstalled = false
        var pluginInstalledByPurrdr = false

        func result(_ type: String, requestID: String?, deviceID: String) -> [String: Any] {
            var result: [String: Any] = [
                "type": type, "request_id": requestID as Any, "plugin_installed": pluginInstalled,
                "paired": pairings[deviceID] != nil, "other_devices": pairings.keys.filter { $0 != deviceID }.count,
            ]
            if type == "push.status.result", pairings[deviceID] != nil {
                result["include_preview"] = previews.contains(deviceID)
                result["notify_shell_done"] = !shellDoneOff.contains(deviceID)
                if let hash = keyHashes[deviceID] { result["key_hash"] = hash }
            }
            return result
        }
    }

    private let pushHost = Mutex(PushHost())

    /// 主機上目前的推播外掛與配對。
    var pushState: PushHost { pushHost.withLock { $0 } }

    /// 使用者自己裝的外掛(主機服務不移除)。
    func installPushPluginOutsidePurrdr() {
        pushHost.withLock { $0.pluginInstalled = true }
    }

    /// 使用者在主機上手動移除外掛(配對留著)。
    func uninstallPushPluginOutsidePurrdr() {
        pushHost.withLock {
            $0.pluginInstalled = false
            $0.pluginInstalledByPurrdr = false
        }
    }

    let port: Int
    private let channel: any Channel
    private let state: Mutex<(log: Log, settings: Settings, sockets: [any Channel], streams: [EventStream])>
    /// 等 app 關閉才送出的 `terminal.closed`(以串流識別碼為 key)。
    private let pendingTerminalClosings = Mutex<[String: String]>([:])
    /// 每條連線定位過的對話紀錄路徑(`enforcesLocatedPaths`)。
    private let locatedPaths = Mutex<[ObjectIdentifier: Set<String>]>([:])
    /// 進行中的上傳(以 upload_id 為 key)。
    private let pendingUploads = Mutex<[String: PendingUpload]>([:])

    /// 開著的事件串流。
    private struct EventStream {
        var socket: any Channel
        var streamID: String
    }

    var address: HostServiceAddress { HostServiceAddress("http://127.0.0.1:\(port)")! }
    /// 配對用的對外位址;請求經 `pairingHTTP` 送到這裡。
    static let publicAddress = HostServiceAddress("studio.example.ts.net")!
    var pairingHTTP: LoopbackHTTP { LoopbackHTTP(port: port) }
    let pairingHost = PairingHostSide(publicAddress: "https://studio.example.ts.net")
    var log: Log { state.withLock { $0.log } }
    /// 開著的事件串流識別碼。
    var openStreams: [String] { state.withLock { $0.streams.map(\.streamID) } }

    private init(port: Int, channel: any Channel, settings: Settings) {
        self.port = port
        self.channel = channel
        state = Mutex((Log(), settings, [], []))
    }

    /// 對每條開著的事件串流推一個 herdr 事件。
    func pushEvent(_ name: String, paneID: String? = nil) {
        for stream in state.withLock({ $0.streams }) {
            var event: [String: Any] = ["type": "events.event", "stream_id": stream.streamID, "event": name]
            event["pane_id"] = paneID
            _ = stream.socket.writeAndFlush(textFrame(Self.json(event), on: stream.socket))
        }
    }

    /// 主機端結束每條事件串流;`code` 有值表示失敗(例如 herdr 的 `events_lost`)。
    func endStreams(code: String? = nil, message: String? = nil, herdrCode: String? = nil) {
        let streams = state.withLock { state in
            defer { state.streams = [] }
            return state.streams
        }
        for stream in streams {
            var ended: [String: Any] = ["type": "events.ended", "stream_id": stream.streamID]
            ended["code"] = code
            ended["message"] = message
            ended["herdr_code"] = herdrCode
            _ = stream.socket.writeAndFlush(textFrame(Self.json(ended), on: stream.socket))
        }
    }

    fileprivate func receivedPing() -> Bool {
        state.withLock {
            $0.log.pings += 1
            return $0.settings.answersPings
        }
    }

    private func textFrame(_ text: String, on socket: any Channel) -> WebSocketFrame {
        recordSent(text)
        return WebSocketFrame(fin: true, opcode: .text, data: socket.allocator.buffer(string: text))
    }

    fileprivate func recordSent(_ text: String) {
        state.withLock { $0.log.sent.append(text) }
    }

    static func start(_ settings: Settings = Settings()) async throws -> FakeHostService {
        let box = ServerBox()
        let bootstrap = ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                let upgrader = NIOWebSocketServerUpgrader(
                    // 上傳的一塊(1 MiB)base64 後超過預設的 16 KiB。
                    maxFrameSize: 4 * 1024 * 1024, automaticErrorHandling: true,
                    shouldUpgrade: { channel, head in
                        guard head.uri == "/v1/ws", box.server?.webSocketRedirectLocation == nil else {
                            return channel.eventLoop.makeSucceededFuture(nil)
                        }
                        // 升級前先移除 HTTP handler,升級後的 WebSocket 位元組才不會流到它。
                        return channel.pipeline.removeHandler(name: "fake-http").map { HTTPHeaders() }
                    },
                    upgradePipelineHandler: { channel, head in
                        let authorization = head.headers.first(name: "Authorization")
                        return channel.eventLoop.makeCompletedFuture {
                            // 分段送來的大訊息(上傳的分塊)併成一個 frame 再處理。
                            try channel.pipeline.syncOperations.addHandler(NIOWebSocketFrameAggregator(
                                minNonFinalFragmentSize: 0, maxAccumulatedFrameCount: 1024, maxAccumulatedFrameSize: 4 * 1024 * 1024))
                            try channel.pipeline.syncOperations.addHandler(
                                WebSocketHandler(server: box.server!, authorization: authorization))
                        }
                    })
                return channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.configureHTTPServerPipeline(
                        withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
                    try channel.pipeline.syncOperations.addHandler(HTTPHandler(server: box.server!), name: "fake-http")
                }
            }
        let channel = try await bootstrap.bind(host: "127.0.0.1", port: 0).get()
        let server = FakeHostService(port: channel.localAddress!.port!, channel: channel, settings: settings)
        box.server = server
        return server
    }

    func stop() async {
        let sockets = state.withLock { $0.sockets }
        for socket in sockets { try? await socket.close() }
        try? await channel.close()
    }

    /// 在主機上撤銷權杖：之後那條連線的下一個訊息被拒。
    func revoke(_ token: String) {
        state.withLock {
            $0.settings.validTokens.remove(token)
            $0.settings.revokedTokens.insert(token)
        }
    }

    func update(_ change: @Sendable (inout Settings) -> Void) {
        state.withLock { change(&$0.settings) }
    }

    /// 主機服務主動推送一個訊息(例如 `transcript.update`)給所有連線。
    func push(_ text: String) async throws {
        let sockets = state.withLock { $0.sockets }
        for socket in sockets {
            recordSent(text)
            let frame = WebSocketFrame(fin: true, opcode: .text, data: socket.allocator.buffer(string: text))
            try await socket.writeAndFlush(frame)
        }
    }

    /// 收到的 WebSocket 訊息中種類是 `type` 的(解析成 JSON 物件)。
    func messages(ofType type: String) -> [[String: Any]] {
        log.messages.compactMap { text in
            guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  object["type"] as? String == type else { return nil }
            return object
        }
    }

    /// 切斷所有 WebSocket 連線(不送 close frame,模擬網路中斷)。
    func dropConnections() async {
        let sockets = state.withLock { state in
            defer {
                state.sockets = []
                state.streams = []
            }
            return state.sockets
        }
        // 斷線的連線定位過的路徑跟著失效(新連線的 Channel 可能重用同一個記憶體位址)。
        locatedPaths.withLock { $0 = [:] }
        for socket in sockets { try? await socket.close() }
    }

    // MARK: - 回應

    enum Outgoing: Equatable {
        case text(String)
        case close(code: UInt16)
    }

    fileprivate func connected(_ socket: any Channel, authorization: String?) -> [Outgoing] {
        state.withLock {
            $0.log.connections += 1
            $0.log.authorizations.append(authorization)
            $0.sockets.append(socket)
        }
        return rejection(for: authorization) ?? []
    }

    fileprivate func respond(to text: String, authorization: String?, socket: any Channel) -> [Outgoing] {
        state.withLock { $0.log.messages.append(text) }
        if let rejection = rejection(for: authorization) { return rejection }
        let settings = state.withLock { $0.settings }
        guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = message["type"] as? String else { return [.text(Self.error(nil, "invalid_message"))] }
        let requestID = message["request_id"] as? String
        switch type {
        case "hello":
            if settings.mutesHello { return [] }
            let version = message["protocol_version"] as? Int ?? 0
            guard settings.supportedProtocolVersions.contains(version) else {
                return [.text(Self.json([
                    "type": "error", "request_id": requestID as Any, "code": "protocol_version_unsupported",
                    "message": "protocol version \(version) is not supported",
                    "supported_protocol_versions": settings.supportedProtocolVersions,
                ]))]
            }
            let readOnly = Self.token(authorization).map(settings.readOnlyTokens.contains) ?? false
            var changing: [String: Any] = ["read_only": readOnly]
            changing["host_service_version"] = settings.hostServiceVersion ?? Self.currentVersion
            if let hostID = settings.hostID { changing["host_id"] = hostID }
            if let features = settings.features { changing["features"] = features }
            if let home = settings.homeDirectory { changing["home_directory"] = home }
            if let key = settings.identityKey, let challenge = message["challenge"] as? String,
               let identity = try? HostIdentityVerifierTests.signed(by: key, challenge: challenge) {
                var signature = identity.challengeSignature ?? ""
                if settings.tamperIdentitySignature { signature = String(repeating: "00", count: 64) }
                changing["host_identity"] = [
                    "noise_public_key": identity.noisePublicKey, "signing_public_key": identity.signingPublicKey,
                    "challenge_signature": signature,
                ]
            }
            return [.text(Self.example("server.welcome.json", requestID: requestID, changing: changing))]
        case "agents.list":
            switch settings.agentsReply {
            case .example: return [.text(Self.example("server.agents-list-result.json", requestID: requestID))]
            case .withoutTabs:
                return [.text(Self.example("server.agents-list-result.json", requestID: requestID, removing: ["tabs", "panes", "layouts"]))]
            case .statuses(let statuses): return [.text(Self.agents(requestID: requestID, statuses: statuses))]
            case .error(let code, let text, let herdrCode): return [.text(Self.error(requestID, code, message: text, herdrCode: herdrCode))]
            case .silent: return []
            }
        case "events.subscribe":
            let streamID = message["stream_id"] as? String ?? ""
            switch settings.subscribeReply {
            case .accept:
                state.withLock { $0.streams.append(EventStream(socket: socket, streamID: streamID)) }
                return [.text(Self.json(["type": "events.subscribe.result", "request_id": requestID as Any, "stream_id": streamID]))]
            case .acceptWithoutReply:
                state.withLock { $0.streams.append(EventStream(socket: socket, streamID: streamID)) }
                return []
            case .error(let code, let text, let herdrCode):
                return [.text(Self.error(requestID, code, message: text, herdrCode: herdrCode))]
            }
        case "events.unsubscribe":
            let streamID = message["stream_id"] as? String
            state.withLock { $0.streams.removeAll { $0.socket === socket && $0.streamID == streamID } }
            return [.text(Self.json(["type": "events.unsubscribe.result", "request_id": requestID as Any]))]
        case let transcript where transcript.hasPrefix("transcript.") || transcript.hasPrefix("conversation."):
            let connection = ObjectIdentifier(socket)
            if settings.enforcesLocatedPaths, transcript == "transcript.window" || transcript == "transcript.follow",
               let path = message["path"] as? String, !(locatedPaths.withLock { $0[connection]?.contains(path) ?? false }) {
                return [.text(Self.error(requestID, "transcript_not_allowed"))]
            }
            let queued = state.withLock { state -> String? in
                guard let queue = state.settings.queuedTranscriptReplies[transcript], let first = queue.first else { return nil }
                state.settings.queuedTranscriptReplies[transcript] = Array(queue.dropFirst())
                return first
            }
            guard let reply = queued ?? settings.transcriptReplies[transcript],
                  var object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
                return [.text(Self.error(requestID, "invalid_message"))]
            }
            object["request_id"] = requestID
            if let streamID = message["stream_id"] { object["stream_id"] = streamID }
            if transcript == "transcript.locate", let path = object["path"] as? String {
                locatedPaths.withLock { _ = $0[connection, default: []].insert(path) }
            }
            return [.text(Self.json(object))]
case "file.stat", "file.read", "files.roots", "files.list", "files.download", "files.text.read", "files.text.write",
             "files.delete", "files.rename", "files.mkdir", "files.move", "files.copy":
            // 依序取用;只剩一則時一直回它。`files.*`(主機檔案管理,#1137)的回應也是原始 JSON(錯誤回應寫 `{"type":"error","code":"files_…"}`)。
            let reply = state.withLock { state -> String? in
                guard let queue = state.settings.fileReplies[type], let first = queue.first else { return nil }
                if queue.count > 1 { state.settings.fileReplies[type] = Array(queue.dropFirst()) }
                return first
            }
            guard let reply, var object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
                return [.text(Self.error(requestID, "invalid_message"))]
            }
            object["request_id"] = requestID
            return [.text(Self.json(object))]
        case "git.status", "git.diff":
            let reply = state.withLock { state -> String? in
                guard let queue = state.settings.gitReplies[type], let first = queue.first else { return nil }
                if queue.count > 1 { state.settings.gitReplies[type] = Array(queue.dropFirst()) }
                return first
            }
            guard let reply, var object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
                return [.text(Self.error(requestID, "invalid_message"))]
            }
            object["request_id"] = requestID
            return [.text(Self.json(object))]
        case "usage.codex", "usage.claude", "usage.antigravity", "antigravity_usage.status", "antigravity_usage.install", "antigravity_usage.remove", "usage.session_context", "claude_usage.status", "claude_usage.install",
            "claude_usage.remove", "directory.list", "slash.list", "authorized_key.restore",
            "claude_hooks.status", "claude_hooks.install", "claude_hooks.remove",
            "agent_activation.status", "agent_activation.enable", "agent_activation.disable", "agent.controls", "agent.controls.switch", "pane.screen_state", "agent.launch_options", "agent.stop", "agent.background":
            if ["claude_usage.install", "claude_usage.remove", "antigravity_usage.install", "antigravity_usage.remove",
                "claude_hooks.install", "claude_hooks.remove", "agent_activation.enable", "agent_activation.disable",
                "authorized_key.restore", "agent.controls.switch", "agent.stop"].contains(type),
               let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
                return [.text(Self.error(requestID, "read_only_device"))]
            }
            let reply = state.withLock { state -> String? in
                guard let queue = state.settings.usageReplies[type], let first = queue.first else { return nil }
                if queue.count > 1 { state.settings.usageReplies[type] = Array(queue.dropFirst()) }
                return first
            }
            guard let reply else {
                let name = "server.\(type.replacingOccurrences(of: ".", with: "-").replacingOccurrences(of: "_", with: "-"))-result.json"
                return [.text(Self.example(name, requestID: requestID))]
            }
            guard var object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
                return [.text(Self.error(requestID, "invalid_message"))]
            }
            object["request_id"] = requestID
            return [.text(Self.json(object))]
        case "device.revoke_self":
            if let token = Self.token(authorization) { revoke(token) }
            return [.text(Self.example("server.device-revoke-self-result.json", requestID: requestID)), .close(code: 1000)]
        case "devices.list", "devices.revoke", "queue.list", "queue.add", "queue.remove", "queue.reorder", "agent_integration.status", "agent_integration.install":
            let reply = state.withLock { state -> String? in
                guard let queue = state.settings.deviceReplies[type], let first = queue.first else { return nil }
                if queue.count > 1 { state.settings.deviceReplies[type] = Array(queue.dropFirst()) }
                return first
            }
            guard let reply, var object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] else {
                return [.text(Self.error(requestID, "invalid_message"))]
            }
            object["request_id"] = requestID
            return [.text(Self.json(object))]
        case "pane.send_keys", "pane.send_text", "agent.prompt":
            if let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
                return [.text(Self.error(requestID, "read_only_device"))]
            }
            let target = message["pane_id"] as? String ?? ""
            if let expected = message["expected_session"] as? String, settings.paneSessions[target] != expected {
                return [.text(Self.error(requestID, "pane_changed", message: "pane \(target) is no longer session \(expected)"))]
            }
            if let expected = message["expected_screen"] as? String,
               Self.fingerprint(settings.paneScreens[target] ?? "") != expected {
                return [.text(Self.error(requestID, "pane_changed", message: "the screen of pane \(target) has changed"))]
            }
            if type == "agent.prompt", let herdrCode = settings.promptHerdrError {
                return [.text(Self.error(requestID, "herdr_error", message: herdrCode, herdrCode: herdrCode))]
            }
            var result: [String: Any] = ["type": type + ".result", "request_id": requestID as Any]
            if type == "agent.prompt" {
                result["delivery"] = settings.promptDelivery
                result["submit_confirmed"] = settings.promptSubmitConfirmed
                result["enter_sent"] = settings.promptEnterSent
            }
            return [.text(Self.json(result))]
        case "workspace.create", "workspace.rename", "tab.rename", "tab.create", "tab.close", "workspace.close", "worktree.create", "agent.start":
            // tab.create／tab.close 與 agent.start 的 launch_pending 是 0.15.0 起(版本沒設定視為最新)。
            let isBefore0150 = settings.hostServiceVersion.flatMap(HostServiceVersion.init).map { $0 < HostServiceVersion(0, 15, 0) } ?? false
            if isBefore0150, type == "tab.create" || type == "tab.close" {
                return [.text(Self.error(requestID, "invalid_message", message: "unknown message type"))]
            }
            if let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
                return [.text(Self.error(requestID, "read_only_device"))]
            }
            if type == "workspace.create", let cwd = message["cwd"] as? String, settings.missingFolders.contains(cwd) || !cwd.hasPrefix("/") {
                // 0.12.0 起資料夾不存在有專屬錯誤碼。
                if let version = settings.hostServiceVersion.flatMap(HostServiceVersion.init), version >= HostServiceVersion(0, 12, 0) {
                    return [.text(Self.error(requestID, "directory_not_found", message: "directory not found"))]
                }
                return [.text(Self.error(requestID, "invalid_message", message: "cwd must be an absolute path to an existing folder on this host"))]
            }
            if let herdrCode = settings.structureHerdrErrors[type] {
                return [.text(Self.error(requestID, "herdr_error", message: herdrCode, herdrCode: herdrCode))]
            }
            if type == "agent.start" {
                if let code = settings.agentStartErrorCode { return [.text(Self.error(requestID, code))] }
                if isBefore0150 {
                    // 舊版主機服務的結果沒有 launch_pending。
                    var object = (try? JSONSerialization.jsonObject(with: Data(Self.example("server.agent-start-result.json", requestID: requestID).utf8)) as? [String: Any]) ?? [:]
                    object.removeValue(forKey: "launch_pending")
                    return [.text(Self.json(object))]
                }
                return [.text(Self.example("server.agent-start-result.json", requestID: requestID, changing: ["launch_pending": settings.agentLaunchPending]))]
            }
            return [.text(Self.example("server.\(type.replacingOccurrences(of: ".", with: "-"))-result.json", requestID: requestID))]
        case "host_service.status", "host_service.update", "host_service.set_auto_update", "host_service.set_channel":
            return [.text(hostServiceReply(type, message: message, requestID: requestID, authorization: authorization, settings: settings))]
        case "push.status", "push.install", "push.remove", "push.update_muted", "push.test":
            return respondToPush(type, message: message, requestID: requestID, authorization: authorization, settings: settings)
        case "sessions.list":
            // 測試給了整份回覆(整台主機的清單等)就直接用它。
            if let reply = state.withLock({ state -> String? in state.settings.usageReplies[type]?.first }),
               var object = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] {
                object["request_id"] = requestID
                return [.text(Self.json(object))]
            }
            // 範例(兩個 session);`cwd` 為 `/empty` 表示資料夾沒有過去的 session(#309)。
            if message["cwd"] as? String == "/empty" { return [.text(Self.example("server.sessions-list-result.json", requestID: requestID, changing: ["sessions": [Any]()]))] }
            return [.text(Self.example("server.sessions-list-result.json", requestID: requestID))]
        case "pane.read":
            let paneID = message["pane_id"] as? String ?? ""
            let screen = message["format"] as? String == "ansi" ? settings.ansiPaneScreens[paneID] ?? settings.paneScreens[paneID] : settings.paneScreens[paneID]
            guard let screen else { return [.text(Self.error(requestID, "herdr_error", message: "pane_not_found", herdrCode: "pane_not_found"))] }
            return [.text(Self.example("server.pane-read-result.json", requestID: requestID, changing: ["text": screen]))]
        case "file.upload.start", "file.upload.chunk":
            if let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
                return [.text(Self.error(requestID, "read_only_device"))]
            }
            return [.text(upload(type, message, requestID: requestID ?? "", settings: settings))]
        case "pane.terminal.open":
            let readOnly = Self.token(authorization).map(settings.readOnlyTokens.contains) == true
            return openTerminal(streamID: requestID ?? "", readOnly: readOnly, reply: settings.paneTerminalReply)
        case "pane.terminal.replay":
            guard let chunks = settings.terminalReplayChunks else { return [.text(Self.error(requestID, "invalid_message"))] }
            var outgoing: [Outgoing] = chunks.enumerated().map { index, bytes in
                .text(Self.json([
                    "type": "pane.terminal.replay.chunk", "request_id": requestID ?? "", "index": settings.terminalReplayIndexes.map { $0[index] } ?? index, "width": 40, "height": 12,
                    "bytes": bytes.base64EncodedString(),
                ]))
            }
            outgoing.append(.text(Self.json([
                "type": "pane.terminal.replay.end", "request_id": requestID ?? "", "chunks": settings.terminalReplayDeclaredChunks ?? chunks.count,
                "width": 40, "height": 12, "history_lines": 0, "cursor_row": 0, "cursor_column": 0,
                "cursor_visible": true, "alt_screen": false, "mouse_mode": "none", "mouse_encoding": "default",
                "application_cursor": false, "application_keypad": false, "bracketed_paste": false, "focus_reporting": false,
                "alternate_scroll": true, "kitty_keyboard_flags": 0,
            ])))
            return outgoing
        case "shell.open":
            if let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
                return [.text(Self.error(requestID, "read_only_device"))]
            }
            if let code = settings.shellOpenErrorCode { return [.text(Self.error(requestID, code))] }
            return [.text(Self.json(["type": "shell.open.result", "request_id": requestID ?? "", "shell_id": settings.shellID]))]
        case "shell.attach":
            guard message["shell_id"] as? String == settings.shellID else { return [.text(Self.error(requestID, "shell_not_found"))] }
            var outgoing: [Outgoing] = [.text(Self.json(["type": "shell.attach.result", "request_id": requestID ?? "", "shell_id": settings.shellID]))]
            outgoing += settings.shellReplayChunks.enumerated().map { index, bytes in
                .text(Self.json([
                    "type": "pane.terminal.replay.chunk", "request_id": requestID ?? "", "index": index, "width": 40, "height": 12,
                    "bytes": bytes.base64EncodedString(),
                ]))
            }
            outgoing.append(.text(Self.json([
                "type": "pane.terminal.replay.end", "request_id": requestID ?? "", "chunks": settings.shellReplayChunks.count,
                "width": 40, "height": 12, "history_lines": 0, "cursor_row": 0, "cursor_column": 0,
                "cursor_visible": true, "alt_screen": false, "mouse_mode": "none", "mouse_encoding": "default",
                "application_cursor": true, "application_keypad": false, "bracketed_paste": true, "focus_reporting": false,
                "alternate_scroll": true, "kitty_keyboard_flags": 0,
            ])))
            return outgoing
        case "shell.close":
            guard message["shell_id"] as? String == settings.shellID else { return [.text(Self.error(requestID, "shell_not_found"))] }
            return [
                .text(Self.json(["type": "shell.close.result", "request_id": requestID ?? ""])),
                .text(Self.json(["type": "shell.closed", "shell_id": settings.shellID, "reason": "closed"])),
            ]
        case "shell.input", "shell.resize", "shell.detach":
            return []
        case "pane.terminal.input", "pane.terminal.resize", "pane.terminal.scroll":
            if let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
                return [.text(Self.error(nil, "read_only_device"))]
            }
            return []
        case "pane.terminal.close":
            let streamID = message["stream_id"] as? String ?? ""
            guard let reason = pendingTerminalClosings.withLock({ $0.removeValue(forKey: streamID) }) else { return [] }
            return [.text(terminalClosed(streamID, ending: "closed", reason: reason))]
        default:
            return [.text(Self.error(requestID, "invalid_message"))]
        }
    }

    /// 管理主機服務(#290):寫入類(`update`、`set_auto_update`)唯讀裝置被拒。
    private func hostServiceReply(
        _ type: String, message: [String: Any], requestID: String?, authorization: String?, settings: Settings
    ) -> String {
        if type != "host_service.status", let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
            return Self.error(requestID, "read_only_device")
        }
        if let code = settings.hostServiceErrorCode { return Self.error(requestID, code) }
        switch type {
        case "host_service.status":
            return Self.reply(settings.hostServiceStatusReply, requestID: requestID)
                ?? Self.example(settings.hostServiceStatusExample, requestID: requestID)
        case "host_service.update":
            return Self.reply(settings.hostServiceUpdateReply, requestID: requestID)
                ?? Self.example(settings.hostServiceUpdateExample, requestID: requestID)
        case "host_service.set_channel":
            return Self.json(["type": "host_service.set_channel.result", "request_id": requestID as Any, "channel": message["channel"] as? String ?? "stable"])
        default:
            return Self.json([
                "type": "host_service.set_auto_update.result", "request_id": requestID as Any, "auto_update": message["enabled"] as? Bool ?? false,
            ])
        }
    }

    /// 換上請求識別碼的 JSON 物件;`nil` 或讀不懂時 `nil`。
    private static func reply(_ object: String?, requestID: String?) -> String? {
        guard let object, var parsed = try? JSONSerialization.jsonObject(with: Data(object.utf8)) as? [String: Any] else { return nil }
        parsed["request_id"] = requestID
        return json(parsed)
    }

    private func respondToPush(
        _ type: String, message: [String: Any], requestID: String?, authorization: String?, settings: Settings
    ) -> [Outgoing] {
        guard let deviceID = message["device_id"] as? String else { return [.text(Self.error(requestID, "invalid_message"))] }
        if type != "push.status", let token = Self.token(authorization), settings.readOnlyTokens.contains(token) {
            return [.text(Self.error(requestID, "read_only_device"))]
        }
        let muted = (message["pairing"] as? [String: Any])?["muted"] as? [String] ?? []
        let reply = pushHost.withLock { host -> [String: Any] in
            func errorReply(_ code: String, _ text: String) -> [String: Any] {
                ["type": "error", "request_id": requestID as Any, "code": code, "message": text]
            }
            switch type {
            case "push.status":
                if let failure = settings.pushStatusFailure { return errorReply("push_plugin_failed", failure) }
            case "push.test":
                guard settings.pushTestPaired else { return errorReply("push_not_paired", "not paired") }
                if let failure = settings.pushTestFailure { return errorReply("push_send_failed", failure) }
                return ["type": "push.test.result", "request_id": requestID as Any]
            case "push.update_muted":
                // 已配對時只改靜音清單，不碰外掛(主機服務的規則)。
                guard host.pairings[deviceID] != nil else { return errorReply("push_not_paired", "not paired") }
                host.pairings[deviceID] = message["muted"] as? [String] ?? []
                if let include = message["include_preview"] as? Bool {
                    if include { host.previews.insert(deviceID) } else { host.previews.remove(deviceID) }
                }
                // 沒帶就保留原值。
                if let notify = message["notify_shell_done"] as? Bool {
                    if notify { host.shellDoneOff.remove(deviceID) } else { host.shellDoneOff.insert(deviceID) }
                }
            case "push.install":
                if !host.pluginInstalled {
                    if let failure = settings.pushInstallFailure { return errorReply("push_plugin_failed", failure) }
                    host.pluginInstalled = true
                    host.pluginInstalledByPurrdr = true
                }
                host.pairings[deviceID] = muted
                host.keyHashes[deviceID] = (message["pairing"] as? [String: Any])?["key"].flatMap { $0 as? String }
                    .flatMap { PushPairingKey(hex: $0)?.hash }
                if (message["pairing"] as? [String: Any])?["include_preview"] as? Bool == true {
                    host.previews.insert(deviceID)
                } else {
                    host.previews.remove(deviceID)
                }
                // 沒帶就是開。
                if (message["pairing"] as? [String: Any])?["notify_shell_done"] as? Bool == false {
                    host.shellDoneOff.insert(deviceID)
                } else {
                    host.shellDoneOff.remove(deviceID)
                }
            case "push.remove":
                host.pairings[deviceID] = nil
                host.keyHashes[deviceID] = nil
                host.previews.remove(deviceID)
                host.shellDoneOff.remove(deviceID)
                if host.pairings.isEmpty && host.pluginInstalledByPurrdr {
                    if let failure = settings.pushRemoveFailure { return errorReply("push_plugin_failed", failure) }
                    host.pluginInstalled = false
                    host.pluginInstalledByPurrdr = false
                }
            default:
                break
            }
            return host.result(type + ".result", requestID: requestID, deviceID: deviceID)
        }
        return [.text(Self.json(reply))]
    }

    /// 分塊上傳：大小、分塊上限與 offset 的檢查照主機服務的 `uploads.rs`;失敗後這次上傳作廢。
    private func upload(_ type: String, _ message: [String: Any], requestID: String, settings: Settings) -> String {
        if type == "file.upload.start" {
            let size = message["size"] as? Int ?? -1
            guard size <= HostServiceProtocol.maximumFileSize else {
                return Self.error(requestID, "upload_too_large", message: "upload is larger than \(HostServiceProtocol.maximumFileSize) bytes")
            }
            guard size >= 0 else { return Self.error(requestID, "invalid_message") }
            if let code = settings.uploadStartError { return Self.error(requestID, code) }
            pendingUploads.withLock { $0[requestID] = PendingUpload(size: size, fileExtension: message["extension"] as? String) }
            return Self.json(["type": "file.upload.start.result", "request_id": requestID, "upload_id": requestID])
        }
        let uploadID = message["upload_id"] as? String ?? ""
        guard var pending = pendingUploads.withLock({ $0.removeValue(forKey: uploadID) }),
              let bytes = (message["bytes"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
            return Self.error(requestID, "invalid_message")
        }
        guard bytes.count <= HostServiceProtocol.maximumFileChunk else { return Self.error(requestID, "upload_too_large") }
        guard message["offset"] as? Int == pending.received.count, pending.received.count + bytes.count <= pending.size else {
            return Self.error(requestID, "invalid_message")
        }
        pending.received.append(bytes)
        var result: [String: Any] = [
            "type": "file.upload.chunk.result", "request_id": requestID, "upload_id": uploadID, "received": pending.received.count,
        ]
        if pending.received.count < pending.size {
            pendingUploads.withLock { $0[uploadID] = pending }
        } else {
            let stored = pending.received
            state.withLock { $0.log.storedUploads.append(stored) }
            let name = "mh1a2b3c-k9x2m4p7" + (pending.fileExtension.map { ".\($0.lowercased())" } ?? "")
            result["path"] = settings.uploadedPath ?? "/Users/demo/.purrdr/uploads/\(name)"
        }
        return Self.json(result)
    }

    /// 主機服務對錄製的 herdr stdout 做的轉接:frame 欄位原樣、加上串流識別碼。
    private func openTerminal(streamID: String, readOnly: Bool, reply: PaneTerminalReply) -> [Outgoing] {
        var outgoing: [Outgoing] = [.text(Self.json([
            "type": "pane.terminal.open.result", "request_id": streamID, "stream_id": streamID, "read_only": readOnly,
        ]))]
        switch reply {
        case .failed(let exitCode, let message):
            var closed: [String: Any] = [
                "type": "pane.terminal.closed", "stream_id": streamID, "ending": "failed", "exit_code": exitCode, "message": message,
            ]
            if sendsCloseCodes { closed["code"] = HostSideTerminalClose.code(failedStderr: message).rawValue }
            outgoing.append(.text(Self.json(closed)))
        case .replay(let fixture):
            var closedReason: String?
            for line in Fixtures.sessionControlLines(fixture) {
                guard let herdr = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                switch herdr["type"] as? String {
                case "terminal.frame":
                    var frame = herdr
                    frame["type"] = "pane.terminal.frame"
                    frame["stream_id"] = streamID
                    frame["encoding"] = nil
                    outgoing.append(.text(Self.json(frame)))
                case "terminal.closed":
                    closedReason = herdr["reason"] as? String ?? ""
                default:
                    continue
                }
            }
            switch closedReason {
            case "detached":
                pendingTerminalClosings.withLock { $0[streamID] = "detached" }
            case let reason?:
                outgoing.append(.text(terminalClosed(streamID, ending: "closed", reason: reason)))
            case nil:
                outgoing.append(.text(terminalClosed(streamID, ending: "disconnected")))
            }
        }
        return outgoing
    }

    private var sendsCloseCodes: Bool { state.withLock { $0.settings.sendsCloseCodes } }

    private func terminalClosed(_ streamID: String, ending: String, reason: String? = nil) -> String {
        var object: [String: Any] = ["type": "pane.terminal.closed", "stream_id": streamID, "ending": ending]
        object["reason"] = reason
        if ending == "closed", sendsCloseCodes { object["code"] = HostSideTerminalClose.code(closedReason: reason).rawValue }
        return Self.json(object)
    }

    fileprivate func pair(_ body: Data) -> (HTTPResponseStatus, String) {
        state.withLock { $0.log.pairRequests.append(body) }
        let settings = state.withLock { $0.settings }
        let code = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["pairing_code"] as? String
        switch code {
        case settings.pairingCode:
            let nonce = pairingHost.begin(url: Self.publicAddress.pairURL, body: body)
            return (.ok, Self.json([
                "device_id": "5f3a9c2e81d04b7a", "device_token": settings.pairedToken, "read_only": false,
                "approval": PairingHostSide.pending(hostNonce: nonce, approvalID: "5f3a9c2e81d04b7a"),
            ]))
        case settings.expiredPairingCode:
            return (.unauthorized, Self.error(nil, "pairing_code_expired"))
        default:
            return (.unauthorized, Self.error(nil, "pairing_code_invalid"))
        }
    }

    fileprivate func reveal(_ body: Data, authorization: String?) -> (HTTPResponseStatus, String) {
        guard Self.token(authorization) == state.withLock({ $0.settings.pairedToken }) else {
            return (.unauthorized, Self.error(nil, "device_token_invalid"))
        }
        guard pairingHost.reveal(body: body) else { return (.badRequest, Self.error(nil, "invalid_message")) }
        return (.ok, Self.json(PairingHostSide.pending(approvalID: "5f3a9c2e81d04b7a")))
    }

    fileprivate var pairRedirectLocation: String? { state.withLock { $0.settings.pairRedirectLocation } }
    fileprivate var webSocketRedirectLocation: String? { state.withLock { $0.settings.webSocketRedirectLocation } }
    fileprivate var revokeRedirectLocation: String? { state.withLock { $0.settings.revokeRedirectLocation } }

    fileprivate func revokeSelf(authorization: String?) -> (HTTPResponseStatus, String) {
        state.withLock { $0.log.revokeAuthorizations.append(authorization) }
        if let token = Self.token(authorization), state.withLock({ $0.settings.validTokens.contains(token) }) {
            revoke(token)
            return (.noContent, "")
        }
        return (.unauthorized, Self.error(nil, "device_token_invalid"))
    }

    private func rejection(for authorization: String?) -> [Outgoing]? {
        let settings = state.withLock { $0.settings }
        let token = Self.token(authorization)
        if let token, settings.validTokens.contains(token) { return nil }
        let code = token.map(settings.revokedTokens.contains) == true ? "device_token_revoked" : "device_token_invalid"
        return [.text(Self.error(nil, code)), .close(code: 4401)]
    }

    private static func token(_ authorization: String?) -> String? {
        guard let authorization, authorization.hasPrefix("Bearer ") else { return nil }
        return String(authorization.dropFirst("Bearer ".count))
    }

    static let examplesDirectory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "vendor/purrdr-host/protocol/examples")

    /// 協定範例，換上這次的請求識別碼。
    private static func example(_ name: String, requestID: String?, changing changes: [String: Any] = [:], removing removed: [String] = []) -> String {
        let data = (try? Data(contentsOf: examplesDirectory.appending(path: name))) ?? Data()
        var object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        object.merge(changes) { _, changed in changed }
        for key in removed { object[key] = nil }
        object["request_id"] = requestID
        return json(object)
    }

    /// Agent 列表範例，換掉指定 Pane 的狀態;範例沒有的 Pane 以第一個 Agent 為樣本加上(session id 依序編號)。
    private static func agents(requestID: String?, statuses: [String: String]) -> String {
        let data = (try? Data(contentsOf: examplesDirectory.appending(path: "server.agents-list-result.json"))) ?? Data()
        var object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        object["request_id"] = requestID
        var agents = object["agents"] as? [[String: Any]] ?? []
        let known = Set(agents.compactMap { $0["pane_id"] as? String })
        if let template = agents.first {
            for (index, paneID) in statuses.keys.filter({ !known.contains($0) }).sorted().enumerated() {
                var agent = template
                agent["pane_id"] = paneID
                if var session = agent["session"] as? [String: Any] {
                    session["value"] = String(format: "00000000-0000-0000-0000-%012d", 100 + index)
                    agent["session"] = session
                }
                agents.append(agent)
            }
        }
        object["agents"] = agents.map { agent in
            var agent = agent
            if let paneID = agent["pane_id"] as? String, let status = statuses[paneID] { agent["status"] = status }
            return agent
        }
        return json(object)
    }

    private static func error(_ requestID: String?, _ code: String, message: String = "failed", herdrCode: String? = nil) -> String {
        var object: [String: Any] = ["type": "error", "code": code, "message": message]
        object["request_id"] = requestID
        object["herdr_code"] = herdrCode
        return json(object)
    }

    /// 主機服務的畫面指紋：文字 UTF-8 bytes 的 SHA-256(小寫 hex)。
    private static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func json(_ object: [String: Any]) -> String {
        // `nil` 的 optional(例如沒有請求識別碼)不寫出來。
        let cleaned = object.compactMapValues { value -> Any? in
            let mirror = Mirror(reflecting: value)
            return mirror.displayStyle == .optional ? mirror.children.first?.value : value
        }
        let data = (try? JSONSerialization.data(withJSONObject: cleaned, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// 伺服器建好之前就要建立 handler 的工廠：先放一個盒子，bind 完再填。
private final class ServerBox: @unchecked Sendable {
    var server: FakeHostService?
}

/// `POST /v1/pair`、`POST /v1/pair/reveal`、`POST /v1/revoke`。
private final class HTTPHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let server: FakeHostService
    private var head: HTTPRequestHead?
    private var body = Data()

    init(server: FakeHostService) {
        self.server = server
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            self.head = head
            body = Data()
        case .body(var buffer):
            body.append(contentsOf: buffer.readBytes(length: buffer.readableBytes) ?? [])
        case .end:
            guard let head else { return }
            var headers = HTTPHeaders()
            let redirectLocation: String? = switch (head.method, head.uri) {
            case (.POST, "/v1/revoke"): server.revokeRedirectLocation
            case (.POST, "/v1/pair"), (.POST, "/v1/pair/reveal"): server.pairRedirectLocation
            case (.GET, "/v1/ws"): server.webSocketRedirectLocation
            default: nil
            }
            let (status, text): (HTTPResponseStatus, String) = switch (head.method, head.uri, redirectLocation) {
            case (_, _, .some): (.temporaryRedirect, "")
            case (.POST, "/v1/pair", nil): server.pair(body)
            case (.POST, "/v1/pair/reveal", nil): server.reveal(body, authorization: head.headers.first(name: "Authorization"))
            case (.POST, "/v1/revoke", nil): server.revokeSelf(authorization: head.headers.first(name: "Authorization"))
            default: (.notFound, "")
            }
            if let redirectLocation { headers.add(name: "Location", value: redirectLocation) }
            headers.add(name: "Content-Length", value: String(text.utf8.count))
            if !text.isEmpty { headers.add(name: "Content-Type", value: "application/json") }
            context.write(wrapOutboundOut(.head(HTTPResponseHead(version: head.version, status: status, headers: headers))), promise: nil)
            if !text.isEmpty {
                context.write(wrapOutboundOut(.body(.byteBuffer(context.channel.allocator.buffer(string: text)))), promise: nil)
            }
            context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
            self.head = nil
        }
    }
}

/// 一條 app 的 WebSocket 連線。
private final class WebSocketHandler: ChannelInboundHandler {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    private let server: FakeHostService
    private let authorization: String?

    init(server: FakeHostService, authorization: String?) {
        self.server = server
        self.authorization = authorization
    }

    func handlerAdded(context: ChannelHandlerContext) {
        send(server.connected(context.channel, authorization: authorization), context: context)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .text:
            var payload = frame.unmaskedData
            let text = payload.readString(length: payload.readableBytes) ?? ""
            send(server.respond(to: text, authorization: authorization, socket: context.channel), context: context)
        case .connectionClose:
            context.close(promise: nil)
        case .ping:
            guard server.receivedPing() else { return }
            context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)), promise: nil)
        default:
            break
        }
    }

    private func send(_ outgoing: [FakeHostService.Outgoing], context: ChannelHandlerContext) {
        for item in outgoing {
            switch item {
            case .text(let text):
                server.recordSent(text)
                let frame = WebSocketFrame(fin: true, opcode: .text, data: context.channel.allocator.buffer(string: text))
                context.writeAndFlush(wrapOutboundOut(frame), promise: nil)
            case .close(let code):
                var data = context.channel.allocator.buffer(capacity: 2)
                data.write(webSocketErrorCode: .unknown(code))
                context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: data)), promise: nil)
            }
        }
    }
}
