import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 帳號頁的中繼綁定(purrdr.ios#1311):輸入權杖 → 部署 → 狀態;權杖依會員區分。
@MainActor
@Suite("中繼綁定:model")
struct RelayBindingModelTests {
    static let accountID = "0123456789abcdef0123456789abcdef"
    static let api = "https://api.cloudflare.com/client/v4"
    static let base = "\(api)/accounts/\(accountID)"
    static let memberA = Member(id: "member-a", identities: [])
    static let memberB = Member(id: "member-b", identities: [])

    static func ok(_ result: String) -> RelayDeployResponse {
        RelayDeployResponse(status: 200, body: Data(#"{"success":true,"errors":[],"result":\#(result)}"#.utf8))
    }

    static func routes() -> [String: RelayDeployResponse] {
        [
            "GET \(api)/user/tokens/verify": ok(#"{"id":"tok-1","status":"active","expires_on":"2027-01-31T00:00:00Z"}"#),
            "GET \(api)/accounts": ok(#"[{"id":"\#(accountID)","name":"Ray"}]"#),
            "GET \(base)/workers/subdomain": ok(#"{"subdomain":"mysub"}"#),
            "GET \(base)/workers/scripts": ok("[]"),
            "PUT \(base)/workers/scripts/purrdr-relay": ok(#"{"id":"purrdr-relay"}"#),
            "POST \(base)/workers/scripts/purrdr-relay/subdomain": ok(#"{"enabled":true}"#),
        ]
    }

    static func artifact() throws -> RelayArtifact {
        let manifest = #"""
        {"version":"1.1.0","mainModule":"index.js","requiredVars":["BACKEND_URL"],
         "initialMetadata":{"main_module":"index.js","bindings":[{"type":"plain_text","name":"BACKEND_URL"}],"migrations":{"new_tag":"v1"}},
         "updateMetadata":{"main_module":"index.js","bindings":[{"type":"plain_text","name":"BACKEND_URL"}]}}
        """#
        return try RelayArtifact(manifestData: Data(manifest.utf8), module: Data("export {};".utf8))
    }

    func makeModel(
        _ routes: [String: RelayDeployResponse] = routes(), backend: FakeBinding = FakeBinding(), tokens: InMemoryRelayTokenStore = InMemoryRelayTokenStore(),
        artifact: RelayArtifact? = try? artifact()
    ) -> (RelayBindingModel, FakeBinding, InMemoryRelayTokenStore, FakeRoutes) {
        let transport = FakeRoutes(routes)
        let model = RelayBindingModel(
            backend: backend, tokens: tokens, transport: transport, artifact: artifact, backendURL: "https://api.purrdr.test/",
            deviceID: { "device-1" }, deviceName: { $0 == "device-9" ? "Studio iPad" : nil })
        return (model, backend, tokens, transport)
    }

    @Test("貼上權杖後部署:成功、權杖存起來(依會員)、輸入欄清空、狀態讀回後台的綁定")
    func firstBinding() async throws {
        let (model, _, tokens, transport) = makeModel()
        await model.load(for: Self.memberA)
        #expect(model.binding == nil)
        model.tokenInput = "  cf-secret \n"
        await model.deploy()

        #expect(model.phase == .done(.deployed))
        #expect(model.binding?.relayURL == "wss://purrdr-relay.mysub.workers.dev")
        #expect(model.tokenInput.isEmpty)
        #expect(model.hasStoredToken)
        #expect(try tokens.token(memberID: "member-a") == "cf-secret")
        #expect(await transport.requests.first?.headers["Authorization"] == "Bearer cf-secret")
        let upload = try #require(await transport.requests.first { $0.method == "PUT" })
        #expect(String(decoding: try #require(upload.body), as: UTF8.self).contains(#""text":"https://api.purrdr.test""#))
    }

    @Test("換登入其他會員:不顯示、也不會用前一位會員的權杖")
    func tokenIsPerMember() async throws {
        let (model, backend, tokens, transport) = makeModel()
        await model.load(for: Self.memberA)
        model.tokenInput = "token-of-a"
        await model.deploy()
        let requestsAfterA = await transport.requests.count

        await backend.forgetBinding()  // 後台依會員回應:B 沒有綁定
        await model.load(for: Self.memberB)
        #expect(model.hasStoredToken == false)
        #expect(model.binding == nil)
        #expect(model.phase == .idle)
        await model.deploy()

        #expect(model.phase == .problem(.tokenMissing))
        #expect(await transport.requests.count == requestsAfterA)
        #expect(try tokens.token(memberID: "member-b") == nil)
        #expect(try tokens.token(memberID: "member-a") == "token-of-a")
    }

    @Test("沒有權杖的手機:帳號頁看得到中繼版本、權杖到期日與上次更新的裝置")
    func statusWithoutToken() async throws {
        let binding = RelayBinding(
            accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-9",
            tokens: [RelayBindingToken(tokenID: "tok-1", expiresAt: Date(timeIntervalSince1970: 1_801_353_600), deviceID: "device-9")])
        let (model, _, _, _) = makeModel(backend: FakeBinding(binding: binding))
        await model.load(for: Self.memberA)

        #expect(model.hasStoredToken == false)
        #expect(model.binding?.relayVersion == "1.1.0")
        #expect(model.binding?.latestTokenExpiry == Date(timeIntervalSince1970: 1_801_353_600))
        #expect(model.updatedDeviceName == "Studio iPad")
    }

    @Test("權杖被 Cloudflare 拒絕:說明問題、不存權杖")
    func rejectedToken() async throws {
        var routes = Self.routes()
        routes["GET \(Self.api)/user/tokens/verify"] = RelayDeployResponse(status: 401, body: Data(#"{"success":false,"errors":[{"code":1000,"message":"bad"}]}"#.utf8))
        let (model, _, tokens, _) = makeModel(routes)
        await model.load(for: Self.memberA)
        model.tokenInput = "bad"
        await model.deploy()

        #expect(model.phase == .problem(.tokenRejected))
        #expect(try tokens.token(memberID: "member-a") == nil)
        #expect(model.tokenInput == "bad")
    }

    @Test("權杖看得到多個帳號:請使用者選,選好後部署")
    func choosesAccount() async throws {
        var routes = Self.routes()
        routes["GET \(Self.api)/accounts"] = Self.ok(#"[{"id":"\#(Self.accountID)","name":"Ray"},{"id":"ffffffffffffffffffffffffffffffff","name":"Work"}]"#)
        let (model, _, _, _) = makeModel(routes)
        await model.load(for: Self.memberA)
        model.tokenInput = "t"
        await model.deploy()
        #expect(model.phase == .chooseAccount([CloudflareAccount(id: Self.accountID, name: "Ray"), CloudflareAccount(id: "ffffffffffffffffffffffffffffffff", name: "Work")]))

        await model.deploy(accountID: Self.accountID)
        #expect(model.phase == .done(.deployed))
    }

    @Test("部署成功但後台回報失敗:說明問題、不存權杖,重試可再回報")
    func reportFailure() async throws {
        let (model, backend, tokens, _) = makeModel(backend: FakeBinding(bindError: BackendError.unreachable))
        await model.load(for: Self.memberA)
        model.tokenInput = "t"
        await model.deploy()

        #expect(model.phase == .problem(.reportFailed))
        #expect(try tokens.token(memberID: "member-a") == nil)
        await backend.setBindError(nil)
        await model.deploy()
        #expect(model.phase == .done(.deployed))
    }

    @Test("這個版本沒有打包中繼程式:不呼叫 Cloudflare")
    func missingArtifact() async throws {
        let (model, _, _, transport) = makeModel(artifact: nil)
        await model.load(for: Self.memberA)
        model.tokenInput = "t"
        await model.deploy()
        #expect(model.phase == .problem(.unavailable))
        #expect(await transport.requests.isEmpty)
    }
}

actor FakeRoutes: RelayDeployTransport {
    private let routes: [String: RelayDeployResponse]
    private(set) var requests: [RelayDeployRequest] = []
    init(_ routes: [String: RelayDeployResponse]) { self.routes = routes }

    func send(_ request: RelayDeployRequest) async throws -> RelayDeployResponse {
        requests.append(request)
        guard let response = routes["\(request.method) \(request.url.absoluteString)"] else { throw URLError(.cannotConnectToHost) }
        return response
    }
}

/// 綁定後 `relayBinding()` 回剛綁定的資料。
actor FakeBinding: RelayBindingBackend {
    private var binding: RelayBinding?
    private var bindError: (any Error)?
    init(binding: RelayBinding? = nil, bindError: (any Error)? = nil) {
        self.binding = binding
        self.bindError = bindError
    }

    func forgetBinding() { binding = nil }
    func setBindError(_ error: (any Error)?) { bindError = error }
    func relayBinding() async throws -> RelayBinding? { binding }

    func bindRelay(accountID: String, relayURL: String, relayVersion: String, deviceID: String) async throws {
        if let bindError { throw bindError }
        binding = RelayBinding(accountID: accountID, relayURL: relayURL, relayVersion: relayVersion, updatedDeviceID: deviceID)
    }

    func reportRelayToken(tokenID: String, expiresAt: Date?, deviceID: String) async throws {
        binding?.tokens = [RelayBindingToken(tokenID: tokenID, expiresAt: expiresAt, deviceID: deviceID)]
    }
}
