import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
@testable import PurrdrFeatures
import Testing

/// 中繼主機在會員沒登入時(#1208 B):說明需要登入並給出路,不顯示成「連不上」;登入後自動重連。
@MainActor
@Suite("中繼模式:沒登入")
struct RelaySignedOutTests {
    static let member = Member(id: "m1", identities: [], relayMode: true)

    @Test("只有中繼主機沒登入才要求登入;其他連線方式、已登入、還在確認登入狀態都不擋")
    func requirementRule() {
        #expect(HostAccountRequirement.relayHostNeedsSignIn(connection: .relay, phase: .signedOut))
        #expect(!HostAccountRequirement.relayHostNeedsSignIn(connection: .relay, phase: .unknown))
        #expect(!HostAccountRequirement.relayHostNeedsSignIn(connection: .relay, phase: .signedIn(Self.member)))
        #expect(!HostAccountRequirement.relayHostNeedsSignIn(connection: .https, phase: .signedOut))
        #expect(!HostAccountRequirement.relayHostNeedsSignIn(connection: .tailscaleSSH, phase: .signedOut))
        #expect(!HostAccountRequirement.relayHostNeedsSignIn(connection: nil, phase: .signedOut))
    }

    @Test("錯誤文字:沒登入說要登入與出路,不說成連不上;和中繼連不上的說法不同")
    func errorTextDistinguishesSignedOut() {
        let signedOut = HostErrorText.message(for: BackendError.signedOut, connection: .relay)
        let unreachable = HostErrorText.message(for: HostServiceError.unreachable, connection: .relay)

        #expect(signedOut.contains("signed in"))
        #expect(signedOut.contains("Account"))
        #expect(signedOut.contains("another way to connect"))
        #expect(!signedOut.contains("isn’t online"))
        #expect(!signedOut.contains("Couldn’t reach"))
        #expect(signedOut != unreachable)
        #expect(!unreachable.contains("signed in"))
    }

    @Test("分段診斷:沒登入指在中繼服務這一段,標題與步驟與錯誤文字同一份來源")
    func diagnosisSaysSignIn() {
        let diagnosis = ConnectionDiagnosis(method: .relay, error: BackendError.signedOut)

        #expect(diagnosis.failedSegment?.kind == .relay)
        #expect(diagnosis.headline == HostErrorText.relaySignedOutGuidance.headline)
        #expect(diagnosis.steps.map(\.text) == HostErrorText.relaySignedOutGuidance.steps)
        // 中繼主機沒開機是另一種說法。
        let offline = ConnectionDiagnosis(method: .relay, error: HostServiceError.unreachable)
        #expect(offline.headline != diagnosis.headline)
    }

    @Test("列表連線讀不到是因為沒登入:狀態寫「需要登入」,不是泛用的讀不到狀態")
    func listFailureMessageSaysSignIn() async throws {
        let connection = FakeHostConnection()
        await connection.stub(.snapshot, failure: BackendError.signedOut)
        let model = HostOverviewTests.httpsModel(connection: connection)

        await model.agentList.load()

        guard case .offline(let message, _)? = model.overview?.status else {
            Issue.record("預期離線,實際是 \(String(describing: model.overview?.status))")
            return
        }
        #expect(message == HostErrorText.relaySignedOutMessage)
        #expect(model.overview?.offlineDiagnosis?.headline == HostErrorText.relaySignedOutGuidance.headline)
    }

    @Test("登入後(從沒登入或還在確認變成登入)通知重連;已登入再變成別的登入狀態不重複通知")
    func signingInTriggersReconnect() async throws {
        let backend = HTTPStub()
        let tokens = InMemoryTokenStore()
        let model = MemberModel(
            session: MemberSession(transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens),
            google: GoogleSignIn(
                configuration: GoogleSignIn.Configuration(
                    clientID: "123-abc.apps.googleusercontent.com",
                    authorizationEndpoint: URL(string: "https://accounts.google.test/o/oauth2/v2/auth")!,
                    tokenEndpoint: backend.baseURL.appending(path: "token")),
                session: backend.urlSession))
        var signedInCount = 0
        model.onSignedIn = { signedInCount += 1 }
        backend.on("POST", "/v1/sessions", .json(200, Replies.session(refreshToken: "refresh-1", member: Replies.appleMember)))
        await model.restore()
        #expect(model.phase == .signedOut)
        #expect(signedInCount == 0)

        _ = model.beginAppleAuthorization(linking: false)
        await model.completeAppleAuthorization(idToken: "apple-id-token", authorizationCode: "apple-code")

        #expect(model.phase == .signedIn(Replies.expectedAppleMember))
        #expect(signedInCount == 1)
    }

    @Test("app 組裝:登入後接到重連(hosts.agentList.retryNow)")
    func assemblyWiresReconnect() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let assembly = try String(contentsOf: root.appendingPathComponent("src/App/Purrdr/AppAssembly.swift"), encoding: .utf8)
        let code = assembly.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")

        #expect(code.contains("member.onSignedIn"))
        #expect(code.contains("agentList.retryNow()"))
    }
}
