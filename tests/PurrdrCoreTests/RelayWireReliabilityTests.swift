import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import PurrdrTestSupport
import Testing

/// 中繼控制通知改解析 JSON(#1068):不再拿字串 `contains` 比對。
@Suite("中繼控制通知:解析 JSON")
struct RelayControlNoticeTests {
    @Test("peer 的 up 與 down、dropped 各自解析")
    func knownNotices() {
        #expect(RelayControlNotice(parsing: #"{"type":"peer","state":"up"}"#) == .peerUp)
        #expect(RelayControlNotice(parsing: #"{"type":"peer","state":"down"}"#) == .peerDown)
        #expect(RelayControlNotice(parsing: #"{"type":"dropped","reason":"host_offline"}"#) == .dropped(reason: "host_offline"))
        #expect(RelayControlNotice(parsing: #"{"type":"dropped"}"#) == .dropped(reason: nil))
    }

    @Test("欄位順序、空白不影響")
    func formattingDoesNotMatter() {
        #expect(RelayControlNotice(parsing: #"{ "state" : "down", "type" : "peer" }"#) == .peerDown)
    }

    @Test("字串裡剛好含 down 或 dropped 不算:state 是 up、別的種類、非 JSON 都不是主機離線")
    func lookalikesAreNotMatched() {
        let lookalikes = [
            #"{"type":"peer","state":"up","note":"down"}"#,
            #"{"type":"other","state":"down"}"#,
            #"{"type":"peer","state":"sundown"}"#,
            #"{"type":"info","reason":"dropped"}"#,
            #"["peer","down"]"#,
            #"peer down"#,
            "",
        ]
        for text in lookalikes {
            #expect(!RelayControlNotice(parsing: text).meansHostUnreachable, "\(text)")
        }
    }

    @Test("主機離線:peer down 與 dropped")
    func hostUnreachableNotices() {
        #expect(RelayControlNotice.peerDown.meansHostUnreachable)
        #expect(RelayControlNotice.dropped(reason: nil).meansHostUnreachable)
        #expect(!RelayControlNotice.peerUp.meansHostUnreachable)
        #expect(!RelayControlNotice.unknown.meansHostUnreachable)
    }
}

/// 中繼 wire 的 pong 等待(#1068):`sendPing` 收到 pong 才返回。
@Suite("中繼 wire:心跳等 pong")
struct RelayPongWaitersTests {
    @Test("pong 到了才放行")
    func waitsForThePong() async throws {
        let pongs = RelayPongWaiters()
        let ticket = pongs.expect()
        let finished = Mutex(false)
        let waiting = Task {
            try await pongs.wait(for: ticket)
            finished.withLock { $0 = true }
        }

        try await waitUntil { pongs.waitingCount == 1 }
        #expect(!finished.withLock { $0 })

        pongs.arrived()
        try await waiting.value
        #expect(finished.withLock { $0 })
    }

    @Test("pong 比等待早到(送出後立刻回):等待馬上返回")
    func earlyPongCounts() async throws {
        let pongs = RelayPongWaiters()
        let ticket = pongs.expect()
        pongs.arrived()

        try await pongs.wait(for: ticket)
    }

    @Test("連線失敗:等待中的以那個錯誤結束,之後的等待也立刻失敗")
    func failureEndsWaiters() async throws {
        let pongs = RelayPongWaiters()
        let ticket = pongs.expect()
        let waiting = Task { try await pongs.wait(for: ticket) }

        pongs.fail(HostServiceError.connectionLost)

        await #expect(throws: HostServiceError.connectionLost) { try await waiting.value }
        let later = pongs.expect()
        await #expect(throws: HostServiceError.connectionLost) { try await pongs.wait(for: later) }
    }

    @Test("呼叫端取消:立刻丟取消,不等 pong")
    func cancellationEndsTheWait() async throws {
        let pongs = RelayPongWaiters()
        let ticket = pongs.expect()
        let waiting = Task { try await pongs.wait(for: ticket) }

        waiting.cancel()

        await #expect(throws: CancellationError.self) { try await waiting.value }
    }

    @Test("沒有被等待的 pong 不放行之後才送的 ping")
    func strayPongDoesNotSatisfyALaterPing() async throws {
        let pongs = RelayPongWaiters()
        let first = pongs.expect()
        pongs.arrived()
        try await pongs.wait(for: first)

        let second = pongs.expect()
        let finished = Mutex(false)
        let waiting = Task {
            try await pongs.wait(for: second)
            finished.withLock { $0 = true }
        }
        try await waitUntil { pongs.waitingCount == 1 }
        #expect(!finished.withLock { $0 })

        pongs.arrived()
        try await waiting.value
    }
}

/// 中繼的 URLSession 拒絕重新導向(#1068,#574 的做法):升級請求帶房間金鑰,跟隨導向會把憑證送到別的主機。
@Suite("中繼 wire:拒絕重新導向")
struct RelayRedirectRefusalTests {
    @Test("重新導向的回呼拿到 nil(不跟隨),呼叫端收到 3xx 回應本身")
    func delegateRefusesRedirects() throws {
        let delegate = RedirectRefusingDelegate()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: "https://relay.example.test/ws"))
        let target = try #require(URL(string: "https://evil.example.test/ws"))
        let task = session.dataTask(with: url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString]))
        let answered = Mutex<[URLRequest?]>([])

        delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: target)) { request in
            answered.withLock { $0.append(request) }
        }

        let answers = answered.withLock { $0 }
        #expect(answers.count == 1)
        #expect(answers.first.flatMap { $0 } == nil)
    }

    @Test("連中繼用的 URLSession 掛的就是拒絕重新導向的 delegate")
    func relaySessionUsesTheRefusingDelegate() {
        let session = URLSessionRelayWireConnecting.makeSession()
        defer { session.invalidateAndCancel() }

        #expect(session.delegate is RedirectRefusingDelegate)
    }
}

/// app 連中繼服務的升級請求(purrdr.host#ADR-0032):路徑 `/v1/app`,房間與金鑰只放 header。
@Suite("中繼 wire:升級請求的路徑與 header")
struct RelayUpgradeRequestTests {
    private static let appKey = String(repeating: "ab", count: 32)
    private static let room = String(repeating: "cd", count: 32)

    @Test("路徑是 /v1/app;Purrdr-Room 與 Purrdr-Relay-Key 帶房間 id 與 app 金鑰")
    func pathAndHeaders() throws {
        let base = try #require(URL(string: "wss://purrdr-relay.example.workers.dev"))

        let request = URLSessionRelayWireConnecting.request(for: base, room: Self.room, appKey: Self.appKey)

        #expect(request.url?.absoluteString == "wss://purrdr-relay.example.workers.dev/v1/app")
        #expect(request.value(forHTTPHeaderField: "Purrdr-Room") == Self.room)
        #expect(request.value(forHTTPHeaderField: "Purrdr-Relay-Key") == Self.appKey)
    }

    @Test("金鑰不進網址,也不用 URLSession 自己管理的 Authorization")
    func keyIsNeverInTheURLOrAuthorization() throws {
        let base = try #require(URL(string: "wss://relay.example.test:8443"))

        let request = URLSessionRelayWireConnecting.request(for: base, room: Self.room, appKey: Self.appKey)

        let url = try #require(request.url?.absoluteString)
        #expect(!url.contains(Self.appKey))
        #expect(!url.contains(Self.room))
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(url == "wss://relay.example.test:8443/v1/app")
    }
}

/// 升級被拒的 HTTP 狀態要對應成看得出原因的錯誤(實機:中繼連不上、診斷卻全是問號,因為其他狀態被當成一般連線中斷)。
@Suite("中繼連線:升級被拒的狀態碼")
struct RelayUpgradeStatusTests {
    private func response(_ status: Int?) -> URLResponse? {
        guard let status else { return nil }
        return HTTPURLResponse(url: URL(string: "https://relay.example/v1/app")!, statusCode: status, httpVersion: nil, headerFields: nil)
    }

    @Test("401 金鑰不被接受、409 裝置已滿、503 連不上(既有行為不變)")
    func knownStatuses() {
        #expect(RelayUpgradeFailure.error(for: response(401)) as? RelayConnectionError == .pairingInvalid)
        #expect(RelayUpgradeFailure.error(for: response(409)) as? RelayConnectionError == .deviceLimit)
        #expect(RelayUpgradeFailure.error(for: response(503)) as? HostServiceError == .unreachable)
    }

    @Test("其他狀態(例如 404、426、500)帶著狀態碼,進階資訊看得到", arguments: [404, 426, 500, 502, 429])
    func otherStatusesCarryTheCode(status: Int) {
        let error = RelayUpgradeFailure.error(for: response(status))

        #expect(error as? RelayConnectionError == .upgradeRejected(status: status))
        #expect("\(error)".contains("\(status)"))
    }

    @Test("沒有 HTTP 回應(例如網路層失敗):維持一般的連線中斷")
    func noResponseStaysConnectionLost() {
        #expect(RelayUpgradeFailure.error(for: response(nil)) as? HostServiceError == .connectionLost)
    }
}
