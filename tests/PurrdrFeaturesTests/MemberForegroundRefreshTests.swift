import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 回前景重讀會員資料(#1194):後台側的變更(開通中繼等)不必登出再登入就看得到。
@MainActor
@Suite("會員:回前景重讀")
struct MemberForegroundRefreshTests {
    let backend = HTTPStub()
    let google = HTTPStub()
    let tokens = InMemoryTokenStore()
    let clock = ClockBox()

    final class ClockBox: @unchecked Sendable {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
    }

    static func memberJSON() -> String {
        #"{"member": {"id": "member-1", "identities": []}}"#
    }

    static let boundRelay = RelayBinding(accountID: "0123456789abcdef0123456789abcdef", relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-9")

    /// 接上中繼綁定(中繼模式選項看它):`binding` 為 `nil` 是沒綁定。
    func attachRelayBinding(to model: MemberModel, binding: RelayBinding?, tokens: InMemoryRelayTokenStore = InMemoryRelayTokenStore()) -> FakeBinding {
        let fake = FakeBinding(binding: binding)
        model.relayBinding = RelayBindingModel(
            backend: fake, tokens: tokens, transport: FakeRoutes([:]), artifact: nil, backendURL: "https://api.purrdr.test",
            deviceID: { "device-1" }, now: { [clock] in clock.date })
        return fake
    }

    /// 擋住 `GET /v1/members/me`,直到測試放行(模擬讀取途中使用者登出又換人登入)。
    actor Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var arrived = false
        private var armed = false
        func arm() { armed = true }
        func pass() async {
            guard armed else { return }
            armed = false
            arrived = true
            await withCheckedContinuation { continuation = $0 }
        }
        func release() { continuation?.resume(); continuation = nil }
    }

    struct GatedTransport: BackendTransport {
        let base: any BackendTransport
        let gate: Gate
        func send(_ request: BackendRequest) async throws -> BackendResponse {
            if request.method == "GET", request.path == "/v1/members/me" { await gate.pass() }
            return try await base.send(request)
        }
    }

    func makeModel(gate: Gate? = nil) -> MemberModel {
        let clock = clock
        let base = URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession)
        let transport: any BackendTransport = gate.map { GatedTransport(base: base, gate: $0) } ?? base
        return MemberModel(
            session: MemberSession(transport: transport, tokenStore: tokens),
            google: GoogleSignIn(
                configuration: GoogleSignIn.Configuration(
                    clientID: "123-abc.apps.googleusercontent.com",
                    authorizationEndpoint: URL(string: "https://accounts.google.test/o/oauth2/v2/auth")!,
                    tokenEndpoint: google.baseURL.appending(path: "token")),
                session: google.urlSession),
            now: { clock.date })
    }

    /// 已登入、之後 `GET /v1/members/me` 依序回 `later`。
    func signedIn(later: [HTTPStub.Reply], gate: Gate? = nil) async throws -> MemberModel {
        try tokens.setRefreshToken("refresh-0")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-1", member: Replies.appleMember)))
        backend.on("GET", "/v1/members/me", replies: [.json(200, Self.memberJSON())] + later)
        let model = makeModel(gate: gate)
        await model.restore()
        guard case .signedIn = model.phase else { throw SetupError.notSignedIn }
        return model
    }

    enum SetupError: Error { case notSignedIn }

    @Test("已登入回前景:讀到綁定後中繼選項出現")
    func foregroundLoadsBindingAndTurnsRelayOn() async throws {
        let model = try await signedIn(later: [])
        let fake = attachRelayBinding(to: model, binding: nil)
        await model.foregroundChanged(isActive: true)
        #expect(!model.relayModeAvailable)

        // 另一台裝置綁定後,這支手機沒有權杖也會在回前景重讀。
        try await fake.bindRelay(accountID: Self.boundRelay.accountID, relayURL: Self.boundRelay.relayURL, relayVersion: "1.1.0", deviceID: "device-9")
        clock.date.addTimeInterval(61)
        await model.foregroundChanged(isActive: true)

        #expect(model.relayModeAvailable)
    }

    @Test("沒綁定的會員看不到中繼選項;別支手機解綁後回前景選項消失")
    func relayOffWhenUnbound() async throws {
        let model = try await signedIn(later: [])
        let fake = attachRelayBinding(to: model, binding: Self.boundRelay)
        await model.foregroundChanged(isActive: true)
        #expect(model.relayModeAvailable)

        await fake.forgetBinding()
        clock.date.addTimeInterval(61)
        await model.foregroundChanged(isActive: true)

        #expect(!model.relayModeAvailable)
    }

    @Test("節流:60 秒內第二次不讀,過了才讀")
    func throttles() async throws {
        let model = try await signedIn(later: [.json(200, Self.memberJSON()), .json(200, Self.memberJSON())])
        clock.date.addTimeInterval(61)
        await model.refreshIfStale()
        #expect(backend.requests(to: "/v1/members/me").count == 2)

        clock.date.addTimeInterval(30)
        await model.refreshIfStale()
        #expect(backend.requests(to: "/v1/members/me").count == 2)

        clock.date.addTimeInterval(31)
        await model.refreshIfStale()
        #expect(backend.requests(to: "/v1/members/me").count == 3)
    }

    @Test("剛讀過(啟動讀取)後馬上回前景不重讀")
    func skipsRightAfterRestore() async throws {
        let model = try await signedIn(later: [.json(200, Self.memberJSON())])

        await model.refreshIfStale()

        #expect(backend.requests(to: "/v1/members/me").count == 1)
    }

    @Test("未登入與還沒確認時不連後台")
    func skipsWhenNotSignedIn() async throws {
        let model = makeModel()
        clock.date.addTimeInterval(61)
        await model.refreshIfStale()
        #expect(backend.requests.isEmpty)

        await model.restore()
        #expect(model.phase == .signedOut)
        let before = backend.requests.count
        clock.date.addTimeInterval(61)
        try tokens.setRefreshToken("refresh-0")
        await model.refreshIfStale()
        #expect(backend.requests.count == before)
        #expect(model.phase == .signedOut)
    }

    @Test("暫時性錯誤:保留快照與登入、不提示、不標連不上")
    func temporaryFailureIsSilent() async throws {
        let model = try await signedIn(later: [.unreachable, .json(503, Replies.error("unavailable"))])
        let before = model.phase
        for _ in 0..<2 {
            clock.date.addTimeInterval(61)

            await model.refreshIfStale()

            #expect(model.phase == before)
            #expect(!model.isConnectionLimited)
            #expect(model.notice == nil)
            #expect(try tokens.refreshToken() != nil)
        }
    }

    @Test("更新權杖被拒(invalid_refresh_token):登出")
    func invalidRefreshTokenSignsOut() async throws {
        let model = try await signedIn(later: [.json(401, Replies.error("invalid_access_token"))])
        backend.on("POST", "/v1/sessions/refresh", .json(401, Replies.error("invalid_refresh_token")))
        clock.date.addTimeInterval(61)

        await model.refreshIfStale()

        #expect(model.phase == .signedOut)
        // 登入失效與操作失敗(`run`)一致:提示「已登出」、清掉連不上旗標(共用 `leaveMember`)。
        #expect(model.notice == .signedOut)
        #expect(model.isConnectionLimited == false)
    }

    @Test("領憑證被告知不能用後,重新讀到綁定:隱藏旗標解除")
    func rereadingBindingClearsTurnedOff() async throws {
        let model = try await signedIn(later: [])
        _ = attachRelayBinding(to: model, binding: Self.boundRelay)
        model.reportRelayNotBound()
        #expect(model.relayReportedNotBound)
        clock.date.addTimeInterval(61)

        await model.foregroundChanged(isActive: true)

        #expect(!model.relayReportedNotBound)
        #expect(model.relayModeAvailable)
    }

    @Test("領憑證被告知沒綁定:隱藏選項並重讀綁定,別支手機解綁了就清掉這支的權杖")
    func notBoundTicketRereadsBinding() async throws {
        let model = try await signedIn(later: [])
        let relayTokens = InMemoryRelayTokenStore()
        try relayTokens.setToken("cf-token", memberID: "member-1")
        let fake = attachRelayBinding(to: model, binding: Self.boundRelay, tokens: relayTokens)
        await model.foregroundChanged(isActive: true)
        #expect(model.relayModeAvailable)
        await fake.forgetBinding()
        let readsBefore = await fake.readCount

        await model.noteRelayNotBound()

        #expect(await fake.readCount == readsBefore + 1)
        #expect(!model.relayModeAvailable)
        #expect(model.relayBinding?.binding == nil)
        #expect(model.relayBinding?.unboundElsewhere == true)
    }

    @Test("foregroundChanged:非 active 不讀,active 才讀")
    func foregroundChangedOnlyReadsWhenActive() async throws {
        let model = try await signedIn(later: [.json(200, Self.memberJSON())])
        clock.date.addTimeInterval(61)

        await model.foregroundChanged(isActive: false)
        #expect(backend.requests(to: "/v1/members/me").count == 1)

        await model.foregroundChanged(isActive: true)
        #expect(backend.requests(to: "/v1/members/me").count == 2)
    }

    @Test("失敗也佔用節流視窗:60 秒內不重試(刻意行為)")
    func failureOccupiesThrottleWindow() async throws {
        let model = try await signedIn(later: [.unreachable, .json(200, Self.memberJSON())])
        clock.date.addTimeInterval(61)
        await model.refreshIfStale()
        #expect(backend.requests(to: "/v1/members/me").count == 2)

        clock.date.addTimeInterval(30)
        await model.refreshIfStale()
        #expect(backend.requests(to: "/v1/members/me").count == 2)
    }

    @Test("讀取途中換了會員登入:舊會員的快照丟棄,不寫回")
    func discardsStaleMemberAfterAccountSwitch() async throws {
        let gate = Gate()
        let model = try await signedIn(later: [.json(200, Self.memberJSON())], gate: gate)
        backend.on("POST", "/v1/sessions", .json(200, Replies.session(refreshToken: "refresh-2", member: Replies.googleMember)))
        clock.date.addTimeInterval(61)
        await gate.arm()
        let refresh = Task { await model.refreshIfStale() }
        while !(await gate.arrived) { await Task.yield() }

        await model.signIn(with: SignInCredential(method: .apple, idToken: "t", nonce: "n", authorizationCode: "c"))
        #expect(model.phase == .signedIn(Replies.expectedGoogleMember))
        await gate.release()
        await refresh.value

        #expect(model.phase == .signedIn(Replies.expectedGoogleMember))
        #expect(!model.relayModeAvailable)
    }
}
