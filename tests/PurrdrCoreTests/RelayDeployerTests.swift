import Foundation
import PurrdrCore
import Testing

/// 首次綁定的中繼部署(purrdr.ios#1311):假的 Cloudflare API 與假的後台,回應格式依 2026-12-12 的實測。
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
        _ routes: [String: CloudflareResponse], backend: FakeRelayBackend = FakeRelayBackend(), subdomainName: String = "purrdr-abc123"
    ) throws -> (RelayDeployer, FakeCloudflare, FakeRelayBackend) {
        let cloudflare = FakeCloudflare(routes)
        let deployer = RelayDeployer(
            transport: cloudflare, backend: backend, artifact: try Self.artifact(),
            backendURL: "https://api.purrdr.test", deviceID: "device-1", makeSubdomainName: { subdomainName }, makeBoundary: { "BOUNDARY" })
        return (deployer, cloudflare, backend)
    }

    @Test("首次部署:驗證權杖、取帳號與子網域、帶 DO migration 上傳、開 workers.dev、回報後台")
    func firstDeployment() async throws {
        let (deployer, cloudflare, backend) = try makeDeployer(Self.happyRoutes())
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
        #expect(sent.allSatisfy { $0.headers["Authorization"] == "Bearer cf-secret" })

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

        let calls = await backend.calls
        #expect(calls == [
            .bind(accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", deviceID: "device-1"),
            .token(tokenID: "tok-1", expiresAt: Date(timeIntervalSince1970: 1_801_353_600), deviceID: "device-1"),
        ])
    }

    @Test("沒有 workers.dev 子網域:以隨機名稱建立")
    func createsSubdomainWhenMissing() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/subdomain"] = Self.failure(404, code: 10007, message: "no subdomain")
        routes["PUT \(Self.base)/workers/subdomain"] = Self.cloudflare(#"{"subdomain":"purrdr-abc123"}"#)
        routes["GET https://purrdr-relay.purrdr-abc123.workers.dev/version"] = Self.version("1.1.0")
        let (deployer, cloudflare, _) = try makeDeployer(routes)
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
        let (deployer, cloudflare, _) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")

        #expect(deployment.outcome == .deployed)
        let upload = try #require(await cloudflare.requests.first { $0.method == .put })
        #expect(!String(decoding: try #require(upload.body), as: UTF8.self).contains("migrations"))
    }

    @Test("已部署的版本相同:不重複上傳,仍回報後台")
    func sameVersionIsNotUploaded() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.1.0")
        let (deployer, cloudflare, backend) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")

        #expect(deployment.outcome == .alreadyCurrent)
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
        #expect(await backend.calls.count == 2)
    }

    @Test("已部署的版本比打包的新:不上傳,提示更新 App")
    func newerDeployedVersionIsKept() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.2.0")
        let (deployer, cloudflare, _) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")

        #expect(deployment.outcome == .newerDeployed(deployedVersion: "1.2.0"))
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
    }

    /// 已綁定中繼、Worker 存在、`/version` 查不到的回應表。
    static func routesWithUnreachableVersion() -> [String: CloudflareResponse] {
        var routes = happyRoutes()
        routes["GET \(base)/workers/scripts"] = scriptsWithRelay
        routes["GET \(relayVersionURL)"] = CloudflareResponse(status: 404, body: Data())
        return routes
    }

    static func binding(
        accountID: String = accountID, relayURL: String = "wss://purrdr-relay.mysub.workers.dev", relayVersion: String = "1.1.0",
        updatedDeviceID: String = "device-9"
    ) -> RelayBinding {
        RelayBinding(accountID: accountID, relayURL: relayURL, relayVersion: relayVersion, updatedDeviceID: updatedDeviceID)
    }

    @Test("查不到已部署的版本、後台也沒記版本:使用者明確操作時才上傳")
    func unknownDeployedVersionIsUploadedOnlyWhenExplicit() async throws {
        let (deployer, cloudflare, _) = try makeDeployer(Self.routesWithUnreachableVersion())
        _ = try await deployer.deploy(token: "t")
        #expect(await cloudflare.requests.contains { $0.method == .put })
    }

    @Test("查不到已部署的版本、後台也沒記版本:自動更新不上傳也不回報")
    func unknownDeployedVersionIsNotUploadedAutomatically() async throws {
        let (deployer, cloudflare, backend) = try makeDeployer(Self.routesWithUnreachableVersion())
        await #expect(throws: RelayDeploymentError.versionUnknown) { try await deployer.deploy(token: "t", isAutomatic: true) }
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
        #expect(await backend.calls.isEmpty)
    }

    @Test("查不到已部署的版本:退回用後台記的版本判斷,後台記的比打包新就不蓋回舊版")
    func unreachableVersionFallsBackToBoundVersion() async throws {
        let (deployer, cloudflare, _) = try makeDeployer(Self.routesWithUnreachableVersion())
        let deployment = try await deployer.deploy(token: "t", bound: Self.binding(relayVersion: "1.2.0"), isAutomatic: true)

        #expect(deployment.outcome == .newerDeployed(deployedVersion: "1.2.0"))
        #expect(await cloudflare.requests.contains { $0.method == .put } == false)
    }

    @Test("查不到已部署的版本、後台記的比打包舊:更新")
    func unreachableVersionUpdatesWhenBoundVersionIsOlder() async throws {
        let (deployer, cloudflare, _) = try makeDeployer(Self.routesWithUnreachableVersion())
        let deployment = try await deployer.deploy(token: "t", bound: Self.binding(relayVersion: "1.0.0"), isAutomatic: true)

        #expect(deployment.outcome == .deployed)
        #expect(await cloudflare.requests.contains { $0.method == .put })
    }

    @Test("換帳號時後台記的版本是舊帳號的:不拿來判斷新帳號的 Worker")
    func boundVersionOfAnotherAccountIsIgnored() async throws {
        let (deployer, cloudflare, _) = try makeDeployer(Self.routesWithUnreachableVersion())
        let otherAccount = Self.binding(accountID: Self.otherAccountID, relayVersion: "9.0.0")
        let deployment = try await deployer.deploy(token: "t", bound: otherAccount, confirmedSwitch: true)

        #expect(deployment.outcome == .deployed)
        #expect(await cloudflare.requests.contains { $0.method == .put })
    }

    @Test("沒部署、後台綁定與實際相符:不覆寫後台的綁定(上次更新的裝置不變),權杖照報")
    func unchangedBindingIsNotReported() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.1.0")
        let (deployer, _, backend) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t", bound: Self.binding())

        #expect(deployment.outcome == .alreadyCurrent)
        #expect(await backend.calls == [.token(tokenID: "tok-1", expiresAt: Date(timeIntervalSince1970: 1_801_353_600), deviceID: "device-1")])
    }

    @Test("已部署的版本比打包的新、後台記的版本相同:不覆寫後台的綁定")
    func newerDeployedWithMatchingBindingIsNotReported() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.2.0")
        let (deployer, _, backend) = try makeDeployer(routes)
        _ = try await deployer.deploy(token: "t", bound: Self.binding(relayVersion: "1.2.0"))

        #expect(await backend.calls.contains { if case .bind = $0 { true } else { false } } == false)
    }

    @Test("沒部署、但後台綁定的網址或版本與實際不符:回報後台修正")
    func mismatchedBindingIsReported() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.1.0")
        let (deployer, _, backend) = try makeDeployer(routes)
        _ = try await deployer.deploy(token: "t", bound: Self.binding(relayURL: "wss://purrdr-relay.old.workers.dev"))
        #expect(await backend.calls.first == .bind(
            accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", deviceID: "device-1"))

        let (versionDeployer, _, versionBackend) = try makeDeployer(routes)
        _ = try await versionDeployer.deploy(token: "t", bound: Self.binding(relayVersion: "1.0.0"))
        #expect(await versionBackend.calls.first == .bind(
            accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", deviceID: "device-1"))
    }

    @Test("實際部署:一律回報後台(上次更新的裝置是這支手機)")
    func deploymentIsAlwaysReported() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.0.0")
        let (deployer, _, backend) = try makeDeployer(routes)
        _ = try await deployer.deploy(token: "t", bound: Self.binding(relayVersion: "1.0.0", updatedDeviceID: "device-9"))
        #expect(await backend.calls.first == .bind(
            accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", deviceID: "device-1"))
    }

    @Test("權杖被拒:不再呼叫其他 API、不回報後台")
    func rejectedToken() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/user/tokens/verify"] = Self.failure(401, code: 1000, message: "Invalid API Token")
        let (deployer, cloudflare, backend) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.tokenRejected) { try await deployer.deploy(token: "bad") }
        #expect(await cloudflare.requests.count == 1)
        #expect(await backend.calls.isEmpty)
    }

    @Test("權杖已過期或停用")
    func inactiveToken() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/user/tokens/verify"] = Self.cloudflare(#"{"id":"tok-1","status":"expired"}"#)
        let (deployer, _, _) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.tokenInactive) { try await deployer.deploy(token: "t") }
    }

    @Test("沒有到期日的權杖:回報後台的到期日是空的")
    func tokenWithoutExpiry() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/user/tokens/verify"] = Self.cloudflare(#"{"id":"tok-1","status":"active"}"#)
        let (deployer, _, backend) = try makeDeployer(routes)
        let deployment = try await deployer.deploy(token: "t")
        #expect(deployment.tokenExpiresAt == nil)
        #expect(await backend.calls.last == .token(tokenID: "tok-1", expiresAt: nil, deviceID: "device-1"))
    }

    @Test("多個帳號:請使用者選;選好後用那個帳號")
    func multipleAccounts() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/accounts"] = Self.cloudflare(#"[{"id":"\#(Self.accountID)","name":"Ray"},{"id":"ffffffffffffffffffffffffffffffff","name":"Work"}]"#)
        let (deployer, _, _) = try makeDeployer(routes)
        let choices = [CloudflareAccount(id: Self.accountID, name: "Ray"), CloudflareAccount(id: "ffffffffffffffffffffffffffffffff", name: "Work")]
        await #expect(throws: RelayDeploymentError.multipleAccounts(choices)) { try await deployer.deploy(token: "t") }
        let deployment = try await deployer.deploy(token: "t", accountID: Self.accountID)
        #expect(deployment.accountID == Self.accountID)
    }

    @Test("帳號清單是空的")
    func noAccount() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.api)/accounts"] = Self.cloudflare("[]")
        let (deployer, _, _) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.noAccount) { try await deployer.deploy(token: "t") }
    }

    @Test("上傳被拒(權限不足):不回報後台")
    func uploadForbidden() async throws {
        var routes = Self.happyRoutes()
        routes["PUT \(Self.base)/workers/scripts/purrdr-relay"] = Self.failure(403, code: 10000, message: "Authentication error")
        let (deployer, _, backend) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.insufficientPermission) { try await deployer.deploy(token: "t") }
        #expect(await backend.calls.isEmpty)
    }

    @Test("上傳失敗:帶 Cloudflare 的錯誤訊息")
    func uploadFailed() async throws {
        var routes = Self.happyRoutes()
        routes["PUT \(Self.base)/workers/scripts/purrdr-relay"] = Self.failure(400, code: 10021, message: "bad script")
        let (deployer, _, _) = try makeDeployer(routes)
        await #expect(throws: RelayDeploymentError.cloudflare(status: 400, code: 10021, message: "bad script")) { try await deployer.deploy(token: "t") }
    }

    @Test("連不上 Cloudflare")
    func unreachable() async throws {
        let (deployer, _, _) = try makeDeployer([:])
        await #expect(throws: RelayDeploymentError.unreachable) { try await deployer.deploy(token: "t") }
    }

    @Test("後台回報失敗:錯誤原樣丟出(已部署,重試時版本相同不會再上傳)")
    func backendFailure() async throws {
        let backend = FakeRelayBackend(bindError: BackendError.unreachable)
        let (deployer, _, _) = try makeDeployer(Self.happyRoutes(), backend: backend)
        await #expect(throws: BackendError.unreachable) { try await deployer.deploy(token: "t") }
    }

    static let otherAccountID = "ffffffffffffffffffffffffffffffff"

    @Test("權杖屬於另一個帳號:先要使用者確認,什麼都不寫、不回報後台")
    func differentAccountNeedsConfirmation() async throws {
        let (deployer, cloudflare, backend) = try makeDeployer(Self.happyRoutes())
        await #expect(throws: RelayDeploymentError.accountChanged(accountID: Self.accountID)) {
            try await deployer.deploy(token: "t", bound: Self.binding(accountID: Self.otherAccountID))
        }
        let sent = await cloudflare.requests
        #expect(sent.contains { $0.method == .put || $0.method == .post } == false)
        #expect(await backend.calls.isEmpty)
    }

    @Test("確認換帳號後:部署到新帳號、回報後台,並帶出舊帳號 ID 讓畫面提示自己刪舊 Worker")
    func confirmedSwitchDeploysToNewAccount() async throws {
        let (deployer, cloudflare, backend) = try makeDeployer(Self.happyRoutes())
        let deployment = try await deployer.deploy(token: "t", accountID: Self.accountID, bound: Self.binding(accountID: Self.otherAccountID), confirmedSwitch: true)

        #expect(deployment.accountID == Self.accountID)
        #expect(deployment.previousAccountID == Self.otherAccountID)
        #expect(await cloudflare.requests.contains { $0.method == .put })
        #expect(await cloudflare.requests.contains { $0.method == .delete } == false)
        #expect(await backend.calls.first == .bind(accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", deviceID: "device-1"))
    }

    @Test("權杖屬於目前綁定的帳號:不需確認、不算換帳號")
    func sameAccountIsNotASwitch() async throws {
        let (deployer, _, _) = try makeDeployer(Self.happyRoutes())
        let deployment = try await deployer.deploy(token: "t", bound: Self.binding(accountID: Self.accountID))
        #expect(deployment.previousAccountID == nil)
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

    @Test("需要更新但打包版沒有比已部署的新:要使用者更新 App,不是自動更新")
    func needsAppUpdateWhenBundleIsNotNewer() {
        #expect(RelayUpdatePolicy.needsAppUpdate(bundledVersion: "1.1.0", deployedVersion: "1.1.0", updateRequired: true))
        #expect(RelayUpdatePolicy.needsAppUpdate(bundledVersion: "1.1.0", deployedVersion: "1.2.0", updateRequired: true))
        #expect(RelayUpdatePolicy.needsAppUpdate(bundledVersion: "1.2.0", deployedVersion: "1.1.0", updateRequired: true) == false)
        #expect(RelayUpdatePolicy.needsAppUpdate(bundledVersion: "1.1.0", deployedVersion: "1.1.0", updateRequired: false) == false)
    }

    @Test("已部署的版本是預發行版:打包的正式版視為較新,會更新")
    func prereleaseDeployedIsOlderThanRelease() async throws {
        var routes = Self.happyRoutes()
        routes["GET \(Self.base)/workers/scripts"] = Self.scriptsWithRelay
        routes["GET \(Self.relayVersionURL)"] = Self.version("1.1.0-beta.1")
        let (deployer, cloudflare, _) = try makeDeployer(routes)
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

/// 記錄收到的回報;`bindError` 讓綁定回報失敗。
actor FakeRelayBackend: RelayBindingBackend {
    enum Call: Equatable {
        case bind(accountID: String, relayURL: String, relayVersion: String, deviceID: String)
        case token(tokenID: String, expiresAt: Date?, deviceID: String)
        case unbind
    }

    private(set) var calls: [Call] = []
    private let bindError: (any Error)?
    private let unbindError: (any Error)?

    init(bindError: (any Error)? = nil, unbindError: (any Error)? = nil) {
        self.bindError = bindError
        self.unbindError = unbindError
    }

    func relayBinding() async throws -> RelayBinding? { nil }

    func bindRelay(accountID: String, relayURL: String, relayVersion: String, deviceID: String) async throws {
        if let bindError { throw bindError }
        calls.append(.bind(accountID: accountID, relayURL: relayURL, relayVersion: relayVersion, deviceID: deviceID))
    }

    func reportRelayToken(tokenID: String, expiresAt: Date?, deviceID: String) async throws {
        calls.append(.token(tokenID: tokenID, expiresAt: expiresAt, deviceID: deviceID))
    }

    func unbindRelay() async throws {
        if let unbindError { throw unbindError }
        calls.append(.unbind)
    }
}
