import Foundation
import PurrdrCore
import Testing

/// 中繼部署(purrdr.ios#1311、#1329):假的 Cloudflare API,回應格式依 2026-12-12 的實測;不再回報後台。
@Suite("中繼部署")
struct RelayDeployerTests {
    static let accountID = "0123456789abcdef0123456789abcdef"
    static let manifestJSON = #"""
    {"version":"1.1.0","mainModule":"index.js","bytes":9,"gzipBytes":9,"requiredVars":["BACKEND_URL"],
     "initialMetadata":{"main_module":"index.js","compatibility_date":"2026-10-01",
       "bindings":[{"type":"durable_object_namespace","name":"ROOM","class_name":"Room"},{"type":"plain_text","name":"BACKEND_URL"}],
       "migrations":{"new_tag":"v1","new_sqlite_classes":["Room"]}},
     "updateMetadata":{"main_module":"index.js","compatibility_date":"2026-10-01",
       "bindings":[{"type":"durable_object_namespace","name":"ROOM","class_name":"Room"},{"type":"plain_text","name":"BACKEND_URL"}]}}
    """#

    static func artifact() throws -> RelayArtifact {
        try RelayArtifact(manifestData: Data(manifestJSON.utf8), module: Data("export {};".utf8))
    }

    static func cloudflare(_ result: String) -> CloudflareResponse {
        CloudflareResponse(status: 200, body: Data(#"{"success":true,"errors":[],"messages":[],"result":\#(result)}"#.utf8))
    }

    static func failure(_ status: Int, code: Int, message: String = "x") -> CloudflareResponse {
        CloudflareResponse(status: status, body: Data(#"{"success":false,"errors":[{"code":\#(code),"message":"\#(message)"}],"messages":[],"result":null}"#.utf8))
    }

    static let verifyActive = cloudflare(#"{"id":"tok-1","status":"active","expires_on":"2027-01-31T00:00:00Z"}"#)
    static let accountsOne = cloudflare(#"[{"id":"\#(accountID)","name":"Ray"}]"#)
    static let subdomainMine = cloudflare(#"{"subdomain":"mysub"}"#)
    static let scriptsWithoutRelay = cloudflare(#"[{"id":"other-worker"}]"#)
    static let scriptsWithRelay = cloudflare(#"[{"id":"other-worker"},{"id":"purrdr-relay"}]"#)
    static let uploaded = cloudflare(#"{"id":"purrdr-relay"}"#)
    static let enabled = cloudflare(#"{"enabled":true,"previews_enabled":false}"#)
    static func version(_ value: String) -> CloudflareResponse {
        CloudflareResponse(status: 200, body: Data(#"{"version":"\#(value)"}"#.utf8))
    }

    static let api = "https://api.cloudflare.com/client/v4"
    static let base = "\(api)/accounts/\(accountID)"
    static let relayVersionURL = "https://purrdr-relay.mysub.workers.dev/version"

    /// 一般首次部署用的回應表(以 `method url` 為鍵)。
    static func happyRoutes() -> [String: CloudflareResponse] {
        [
            "GET \(api)/user/tokens/verify": verifyActive,
            "GET \(api)/accounts": accountsOne,
            "GET \(base)/workers/subdomain": subdomainMine,
            "GET \(base)/workers/scripts": scriptsWithoutRelay,
            "PUT \(base)/workers/scripts/purrdr-relay": uploaded,
            "POST \(base)/workers/scripts/purrdr-relay/subdomain": enabled,
        ]
    }

    func makeDeployer(
        _ routes: [String: CloudflareResponse], subdomainName: String = "purrdr-abc123"
    ) throws -> (RelayDeployer, FakeCloudflare) {
        let cloudflare = FakeCloudflare(routes)
        let deployer = RelayDeployer(
            transport: cloudflare, artifact: try Self.artifact(),
            variables: ["BACKEND_URL": "https://api.purrdr.test"], makeSubdomainName: { subdomainName }, makeBoundary: { "BOUNDARY" })
        return (deployer, cloudflare)
    }

    @Test("首次部署:驗證權杖、取帳號與子網域、帶 DO migration 上傳、開 workers.dev,不呼叫後台")
    func firstDeployment() async throws {
        let (deployer, cloudflare) = try makeDeployer(Self.happyRoutes())
        let deployment = try await deployer.deploy(token: "cf-secret")

        #expect(deployment.accountID == Self.accountID)
        #expect(deployment.relayURL == "wss://purrdr-relay.mysub.workers.dev")
        #expect(deployment.version == "1.1.0")
        #expect(deployment.outcome == .deployed)
        #expect(deployment.tokenID == "tok-1")
        #expect(deployment.tokenExpiresAt == Date(timeIntervalSince1970: 1_801_353_600))

        let sent = await cloudflare.requests
        #expect(sent.map { "\($0.method) \($0.url.absoluteString)" } == [
            "GET \(Self.api)/user/tokens/verify",
            "GET \(Self.api)/accounts",
            "GET \(Self.base)/workers/subdomain",
            "GET \(Self.base)/workers/scripts",
            "PUT \(Self.base)/workers/scripts/purrdr-relay",
            "POST \(Self.base)/workers/scripts/purrdr-relay/subdomain",
        ])
        #expect(sent.allSatisfy { $0.url.host?.hasSuffix("cloudflare.com") == true && $0.headers["Authorization"] == "Bearer cf-secret" })

        let upload = try #require(sent.first { $0.method == .put })
        #expect(upload.headers["Content-Type"] == "multipart/form-data; boundary=BOUNDARY")
        let body = String(decoding: try #require(upload.body), as: UTF8.self)
        #expect(body.contains(#"name="metadata""#))
        #expect(body.contains(#""new_sqlite_classes":["Room"]"#))
        #expect(body.contains(#""text":"https:\/\/api.purrdr.test""#) || body.contains(#""text":"https://api.purrdr.test""#))
        #expect(body.contains(#"name="index.js"; filename="index.js""#))
        #expect(body.contains("Content-Type: application/javascript+module"))
        #expect(body.contains("export {};"))
        let enable = try #require(sent.last)
        #expect(String(decoding: try #require(enable.body), as: UTF8.self).contains(#""enabled":true"#))
    }

    @Test("沒有 workers.dev 子網域:以隨機名稱建立")
    func createsSubdomainWhenMissing() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/subdomain"] = Self.failure(404, code: 10007, message: "no subdomain")
        routes["PUT \(Self.base)/workers/subdomain"] = Self.cloudflare(#"{"subdomain":"purrdr-abc123"}"#)
        routes["GET https://purrdr-relay.purrdr-abc123.workers.dev/version"] = Self.version("1.1.0")
        let (deployer, cloudflare) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")

        #expect(deployment.relayURL == "wss://purrdr-relay.purrdr-abc123.workers.dev")
        let create = try #require(await cloudflare.requests.first { $0.method == .put && $0.url.path.hasSuffix("/workers/subdomain") })
        #expect(String(decoding: try #require(create.body), as: UTF8.self) == #"{"subdomain":"purrdr-abc123"}"#)
    }

    @Test("已有 Worker 且版本較舊:用不帶 migration 的 metadata 更新")
    func updatesOlderRelay() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.0.0")
        let (deployer, cloudflare) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")

        #expect(deployment.outcome == .deployed)
        let upload = try #require(await cloudflare.requests.first { $0.method == .put })
        #expect(!String(decoding: try #require(upload.body), as: UTF8.self).contains("migrations"))
    }

    @Test("已部署的版本相同:不重複上傳")
    func sameVersionIsNotUploaded() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.1.0")
        let (deployer, cloudflare) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")

        #expect(deployment.outcome == .alreadyCurrent)
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
    }

    @Test("已部署的版本比打包的新:不上傳,提示更新 App,版本以 Worker 的為準")
    func newerDeployedVersionIsKept() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.2.0")
        let (deployer, cloudflare) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")

        #expect(deployment.outcome == .newerDeployed(deployedVersion: "1.2.0"))
        #expect(deployment.version == "1.2.0")
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
    }

    /// Worker 存在、`/version` 查不到的回應表。
    static func routesWithUnreachableVersion() -> [String: CloudflareResponse] {
        var routes = happyRoutes()
        routes["GET \(base)/workers/scripts"] = scriptsWithRelay
        routes["GET \(relayVersionURL)"] = CloudflareResponse(status: 404, body: Data())
        return routes
    }

    @Test("查不到已部署的版本、本機也沒記版本:使用者明確操作時才上傳")
    func unknownDeployedVersionIsUploadedOnlyWhenExplicit() async throws {
        let (deployer, cloudflare) = try makeDeployer(Self.routesWithUnreachableVersion())
        _ = try await deployer.deploy(token: "t")
        #expect(await cloudflare.requests.contains { $0.method == .put })
    }

    @Test("查不到已部署的版本、本機也沒記版本:自動更新不上傳")
    func unknownDeployedVersionIsNotUploadedAutomatically() async throws {
        let (deployer, cloudflare) = try makeDeployer(Self.routesWithUnreachableVersion())
        await #expect(throws: RelayDeploymentError.versionUnknown) { try await deployer.deploy(token: "t", isAutomatic: true) }
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
    }

    @Test("查不到已部署的版本:退回用本機記的版本判斷,記的比打包新就不蓋回舊版")
    func unreachableVersionFallsBackToKnownVersion() async throws {
        let (deployer, cloudflare) = try makeDeployer(Self.routesWithUnreachableVersion())
        let deployment = try await deployer.deploy(token: "t", knownVersions: [Self.accountID: "1.2.0"], isAutomatic: true)

        #expect(deployment.outcome == .newerDeployed(deployedVersion: "1.2.0"))
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
    }

    @Test("查不到已部署的版本、本機記的比打包舊:更新")
    func unreachableVersionUpdatesWhenKnownVersionIsOlder() async throws {
        let (deployer, cloudflare) = try makeDeployer(Self.routesWithUnreachableVersion())
        let deployment = try await deployer.deploy(token: "t", knownVersions: [Self.accountID: "1.0.0"], isAutomatic: true)

        #expect(deployment.outcome == .deployed)
        #expect(await cloudflare.requests.contains { $0.method == .put })
    }

    @Test("本機記的版本是別的帳號的:不拿來判斷這個帳號的 Worker")
    func knownVersionOfAnotherAccountIsIgnored() async throws {
        let (deployer, cloudflare) = try makeDeployer(Self.routesWithUnreachableVersion())
        let deployment = try await deployer.deploy(token: "t", knownVersions: [Self.otherAccountID: "9.0.0"])

        #expect(deployment.outcome == .deployed)
        #expect(await cloudflare.requests.contains { $0.method == .put })
    }

    static let otherAccountID = "ffffffffffffffffffffffffffffffff"

    @Test("權杖被拒:不再呼叫其他 API")
    func rejectedToken() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/user/tokens/verify"] = Self.failure(401, code: 1000, message: "Invalid API Token")
        let (deployer, cloudflare) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.tokenRejected) { try await deployer.deploy(token: "bad") }
        #expect(await cloudflare.requests.count == 1)
    }

    @Test("權杖已過期或停用")
    func inactiveToken() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/user/tokens/verify"] = Self.cloudflare(#"{"id":"tok-1","status":"expired"}"#)
        let (deployer, _) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.tokenInactive) { try await deployer.deploy(token: "t") }
    }

    @Test("沒有到期日的權杖:到期日是空的")
    func tokenWithoutExpiry() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/user/tokens/verify"] = Self.cloudflare(#"{"id":"tok-1","status":"active"}"#)
        let (deployer, _) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")
        #expect(deployment.tokenExpiresAt == nil)
    }

    @Test("多個帳號:請使用者選;選好後用那個帳號")
    func multipleAccounts() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/accounts"] = Self.cloudflare(#"[{"id":"\#(Self.accountID)","name":"Ray"},{"id":"ffffffffffffffffffffffffffffffff","name":"Work"}]"#)
        let (deployer, _) = try makeDeployer(routes)
        let choices = [CloudflareAccount(id: Self.accountID, name: "Ray"), CloudflareAccount(id: "ffffffffffffffffffffffffffffffff", name: "Work")]
        await #expect(throws: RelayDeploymentError.multipleAccounts(choices)) { try await deployer.deploy(token: "t") }
        let deployment = try await deployer.deploy(token: "t", accountID: Self.accountID)
        #expect(deployment.accountID == Self.accountID)
    }

    @Test("帳號清單是空的")
    func noAccount() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/accounts"] = Self.cloudflare("[]")
        let (deployer, _) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.noAccount) { try await deployer.deploy(token: "t") }
    }

    @Test("上傳被拒(權限不足)")
    func uploadForbidden() async throws {
        var routes = Self.happyRoutes()
        routes["PUT \(Self.base)/workers/scripts/purrdr-relay"] = Self.failure(403, code: 10000, message: "Authentication error")
        let (deployer, _) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.insufficientPermission) { try await deployer.deploy(token: "t") }
    }

    @Test("上傳失敗:帶 Cloudflare 的錯誤訊息")
    func uploadFailed() async throws {
        var routes = Self.happyRoutes()
        routes["PUT \(Self.base)/workers/scripts/purrdr-relay"] = Self.failure(400, code: 10021, message: "bad script")
        let (deployer, _) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.cloudflare(status: 400, code: 10021, message: "bad script")) { try await deployer.deploy(token: "t") }
    }

    @Test("連不上 Cloudflare")
    func unreachable() async throws {
        let (deployer, _) = try makeDeployer([:])
        await #expect(throws: RelayDeploymentError.unreachable) { try await deployer.deploy(token: "t") }
    }

    @Test("進度依序回報,不再有「回報後台」這一步")
    func progressSteps() async throws {
        let (deployer, _) = try makeDeployer(Self.happyRoutes())
        let steps = StepRecorder()
        _ = try await deployer.deploy(token: "t") { steps.append($0) }
        #expect(steps.values == [.checkingToken, .findingAccount, .preparingAddress, .uploading, .publishing])
    }

    @Test("建立權杖的連結帶預先勾好的權限")
    func tokenCreationLink() throws {
        let link = CloudflareTokenLink.url.absoluteString
        #expect(link.hasPrefix("https://dash.cloudflare.com/profile/api-tokens?"))
        let decoded = try #require(link.removingPercentEncoding)
        #expect(decoded.contains(#"{"key":"workers_scripts","type":"edit"}"#))
        #expect(decoded.contains(#"{"key":"account_settings","type":"read"}"#))
    }

    @Test("產物缺少必填變數時不能組出上傳內容")
    func artifactNeedsRequiredVars() throws {
        let artifact = try Self.artifact()
        #expect(throws: RelayArtifactError.missingVariable("BACKEND_URL")) { try artifact.metadata(initial: true, variables: [:]) }
    }

    @Test("產物的 manifest 壞掉")
    func malformedManifest() {
        #expect(throws: RelayArtifactError.malformedManifest) { try RelayArtifact(manifestData: Data("nope".utf8), module: Data()) }
    }

    // MARK: - 只往新版更新與需要更新(#1312)

    @Test("自動更新規則:打包版比已部署的新才更新,相同或較舊都不更新")
    func autoUpdateOnlyForwards() {
        #expect(RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: "1.2.0", deployedVersion: "1.1.0"))
        #expect(RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: "1.10.0", deployedVersion: "1.9.0"))
        #expect(RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: "1.1.0", deployedVersion: "1.1.0") == false)
        #expect(RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: "1.1.0", deployedVersion: "1.2.0") == false)
    }

    @Test("自動更新規則:已部署的版本看不懂時,打包版看得懂就更新;打包版看不懂不動")
    func autoUpdateWithUnparsableVersions() {
        #expect(RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: "1.1.0", deployedVersion: "weird"))
        #expect(RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: "weird", deployedVersion: "1.1.0") == false)
    }

    @Test("版本關係:打包版較新、相同、已部署較新,任一邊看不懂是無法比較")
    func versionRelation() {
        #expect(RelayUpdatePolicy.relation(bundledVersion: "1.2.0", deployedVersion: "1.1.0") == .bundledNewer)
        #expect(RelayUpdatePolicy.relation(bundledVersion: "1.1.0", deployedVersion: "1.1.0") == .same)
        #expect(RelayUpdatePolicy.relation(bundledVersion: "1.1.0", deployedVersion: "1.2.0") == .deployedNewer)
        #expect(RelayUpdatePolicy.relation(bundledVersion: "1.1.0", deployedVersion: "weird") == .incomparable)
        #expect(RelayUpdatePolicy.relation(bundledVersion: "weird", deployedVersion: "1.1.0") == .incomparable)
    }

    @Test("已部署的比打包版新:要使用者更新 App;相同、較舊或看不懂都不是")
    func deployedNewerNeedsAppUpdate() {
        #expect(RelayUpdatePolicy.isDeployedNewer(bundledVersion: "1.1.0", deployedVersion: "1.2.0"))
        #expect(RelayUpdatePolicy.isDeployedNewer(bundledVersion: "1.1.0", deployedVersion: "1.1.0") == false)
        #expect(RelayUpdatePolicy.isDeployedNewer(bundledVersion: "1.2.0", deployedVersion: "1.1.0") == false)
        #expect(RelayUpdatePolicy.isDeployedNewer(bundledVersion: "1.1.0", deployedVersion: "weird") == false)
    }

    @Test("已部署的版本是預發行版:打包的正式版視為較新,會更新")
    func prereleaseDeployedIsOlderThanRelease() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.1.0-beta.1")
        let (deployer, cloudflare) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "tok")
        #expect(deployment.outcome == .deployed)
        #expect(await cloudflare.requests.contains { $0.method == .put })
    }
}

/// 以 `method url` 查表回應的假 Cloudflare;查不到的請求視為連不上。
actor FakeCloudflare: CloudflareTransport {
    private let routes: [String: CloudflareResponse]
    private(set) var requests: [CloudflareRequest] = []

    init(_ routes: [String: CloudflareResponse]) { self.routes = routes }

    func send(_ request: CloudflareRequest) async throws -> CloudflareResponse {
        requests.append(request)
        guard let response = routes["\(request.method) \(request.url.absoluteString)"] else { throw URLError(.cannotConnectToHost) }
        return response
    }
}

/// 收集部署進度。
final class StepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [RelayDeployStep] = []

    func append(_ step: RelayDeployStep) { lock.withLock { recorded.append(step) } }
    var values: [RelayDeployStep] { lock.withLock { recorded } }
}
