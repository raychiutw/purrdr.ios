import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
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
@Suite("中繼 wire:心跳等 pong", .timeLimit(.minutes(1)))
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

        for _ in 0..<50 { await Task.yield() }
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
        for _ in 0..<50 { await Task.yield() }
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
