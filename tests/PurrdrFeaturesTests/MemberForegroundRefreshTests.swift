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

    static func memberJSON(relay: Bool) -> String {
        #"{"member": {"id": "member-1", "identities": [], "relayMode": \#(relay)}}"#
    }

    func makeModel() -> MemberModel {
        let clock = clock
        return MemberModel(
            session: MemberSession(transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens),
            google: GoogleSignIn(
                configuration: GoogleSignIn.Configuration(
                    clientID: "123-abc.apps.googleusercontent.com",
                    authorizationEndpoint: URL(string: "https://accounts.google.test/o/oauth2/v2/auth")!,
                    tokenEndpoint: google.baseURL.appending(path: "token")),
                session: google.urlSession),
            now: { clock.date })
    }

    /// 已登入(relayMode 為 false)、之後 `GET /v1/members/me` 依序回 `later`。
    func signedIn(later: [HTTPStub.Reply]) async throws -> MemberModel {
        try tokens.setRefreshToken("refresh-0")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-1", member: Replies.appleMember)))
        backend.on("GET", "/v1/members/me", replies: [.json(200, Self.memberJSON(relay: false))] + later)
        let model = makeModel()
        await model.restore()
        guard case .signedIn = model.phase else { throw SetupError.notSignedIn }
        return model
    }

    enum SetupError: Error { case notSignedIn }

    @Test("已登入回前景:重讀一次並更新快照,relayMode 轉真後中繼選項出現")
    func refreshesAndTurnsRelayOn() async throws {
        let model = try await signedIn(later: [.json(200, Self.memberJSON(relay: true))])
        #expect(!model.relayModeAvailable)
        clock.date.addTimeInterval(61)

        await model.refreshIfStale()

        #expect(backend.requests(to: "/v1/members/me").count == 2)
        #expect(model.relayModeAvailable)
    }

    @Test("relayMode 由真轉假,中繼選項消失")
    func refreshTurnsRelayOff() async throws {
        let model = try await signedIn(later: [.json(200, Self.memberJSON(relay: true)), .json(200, Self.memberJSON(relay: false))])
        clock.date.addTimeInterval(61)
        await model.refreshIfStale()
        #expect(model.relayModeAvailable)
        clock.date.addTimeInterval(61)

        await model.refreshIfStale()

        #expect(!model.relayModeAvailable)
    }

    @Test("節流:60 秒內第二次不讀,過了才讀")
    func throttles() async throws {
        let model = try await signedIn(later: [.json(200, Self.memberJSON(relay: true)), .json(200, Self.memberJSON(relay: true))])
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
        let model = try await signedIn(later: [.json(200, Self.memberJSON(relay: true))])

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
    }

    @Test("後台關閉後營運者重新開通:隱藏旗標解除")
    func reEnablingClearsTurnedOff() async throws {
        let model = try await signedIn(later: [.json(200, Self.memberJSON(relay: true))])
        model.reportRelayNotEnabled()
        #expect(model.relayWasTurnedOff)
        clock.date.addTimeInterval(61)

        await model.refreshIfStale()

        #expect(!model.relayWasTurnedOff)
        #expect(model.relayModeAvailable)
    }
}
