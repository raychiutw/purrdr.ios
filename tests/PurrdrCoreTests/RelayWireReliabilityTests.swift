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

        try await Task.sleep(for: .milliseconds(100))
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
        try await Task.sleep(for: .milliseconds(50))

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
        try await Task.sleep(for: .milliseconds(50))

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
        try await Task.sleep(for: .milliseconds(100))
        #expect(!finished.withLock { $0 })

        pongs.arrived()
        try await waiting.value
    }
}

/// 中繼的 URLSession 拒絕重新導向(#1068,#574 的做法):升級請求帶 Bearer 憑證,跟隨導向會把憑證送到別的主機。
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

/// 領中繼憑證時的取消(#1068):取消不是「連不上」,要穿過去,重連才會停下。
@Suite("中繼領憑證:取消穿過")
struct RelayTicketCancellationTests {
    /// 刷新權杖照常成功,其餘請求都丟取消。
    struct CancellingBackend: BackendTransport {
        func send(_ request: BackendRequest) async throws -> BackendResponse {
            if request.path == "/v1/sessions/refresh" {
                let expiresAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(900))
                return BackendResponse(status: 200, body: Data(#"""
                    {"accessToken": "access-1", "accessTokenExpiresAt": "\#(expiresAt)", "refreshToken": "refresh-2",
                     "member": {"id": "6f1c2b0e-5d4a-4c7e-9a7b-3e2f1d0c9b8a", "identities": []}}
                    """#.utf8))
            }
            throw CancellationError()
        }
    }

    @Test("領憑證被取消:丟 CancellationError,不是 unreachable")
    func cancellationIsNotUnreachable() async throws {
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        let session = MemberSession(transport: CancellingBackend(), tokenStore: tokens)
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let tickets = MemberRelayTickets(session: session, keyHash: String(repeating: "ab", count: 32), deviceID: deviceID)

        await #expect(throws: CancellationError.self) { _ = try await tickets.ticket() }
    }
}
