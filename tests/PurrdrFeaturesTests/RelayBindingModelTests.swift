import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 帳號頁的中繼服務清單(purrdr.ios#1311、#1329):依 Cloudflare 帳號 ID 存放、不綁會員、不呼叫後台。
@MainActor
@Suite("中繼服務:model")
struct RelayBindingModelTests {
    static let accountID = "0123456789abcdef0123456789abcdef"
    static let otherAccountID = "ffffffffffffffffffffffffffffffff"
    static let api = "https://api.cloudflare.com/client/v4"
    static let relayURL = "wss://purrdr-relay.mysub.workers.dev"
    static let relayURLOfOther = "wss://purrdr-relay.worksub.workers.dev"

    static func ok(_ result: String) -> CloudflareResponse {
        CloudflareResponse(status: 200, body: Data(#"{"success":true,"errors":[],"result":\#(result)}"#.utf8))
    }

    /// 一個帳號部署用的回應表;`deployed` 是 Worker 已有的版本(`nil` 是還沒部署)。
    static func routes(account: String = accountID, subdomain: String = "mysub", tokenID: String = "tok-1", deployed: String? = nil) -> [String: CloudflareResponse] {
        let base = "\(api)/accounts/\(account)"
        var routes = [
            "GET \(api)/user/tokens/verify": ok(#"{"id":"\#(tokenID)","status":"active","expires_on":"2027-01-31T00:00:00Z"}"#),
            "GET \(api)/accounts": ok(#"[{"id":"\#(account)","name":"Ray"}]"#),
            "GET \(base)/workers/subdomain": ok(#"{"subdomain":"\#(subdomain)"}"#),
            "GET \(base)/workers/scripts": ok(deployed == nil ? "[]" : #"[{"id":"purrdr-relay"}]"#),
            "PUT \(base)/workers/scripts/purrdr-relay": ok(#"{"id":"purrdr-relay"}"#),
            "POST \(base)/workers/scripts/purrdr-relay/subdomain": ok(#"{"enabled":true}"#),
            "DELETE \(base)/workers/scripts/purrdr-relay?force=true": ok(#"{"id":"purrdr-relay"}"#),
        ]
        if let deployed {
            routes["GET https://purrdr-relay.\(subdomain).workers.dev/version"] = CloudflareResponse(status: 200, body: Data(#"{"version":"\#(deployed)"}"#.utf8))
        }
        return routes
    }

    static func artifact() throws -> RelayArtifact {
        let manifest = #"""
        {"version":"1.1.0","mainModule":"index.js","requiredVars":["BACKEND_URL"],
         "initialMetadata":{"main_module":"index.js","bindings":[{"type":"plain_text","name":"BACKEND_URL"}],"migrations":{"new_tag":"v1"}},
         "updateMetadata":{"main_module":"index.js","bindings":[{"type":"plain_text","name":"BACKEND_URL"}]}}
        """#
        return try RelayArtifact(manifestData: Data(manifest.utf8), module: Data("export {};".utf8))
    }

    struct Parts {
        var model: RelayBindingModel
        var services: InMemoryRelayServiceStore
        var tokens: InMemoryRelayTokenStore
        var transport: FakeRoutes
        var changes: RelayBindingChangeCounter
    }

    func makeModel(
        _ routes: [String: CloudflareResponse] = routes(), services: InMemoryRelayServiceStore = InMemoryRelayServiceStore(),
        tokens: InMemoryRelayTokenStore = InMemoryRelayTokenStore(), artifact: RelayArtifact? = try? artifact(),
        now: @escaping @MainActor () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) }
    ) -> Parts {
        let transport = FakeRoutes(routes)
        let changes = RelayBindingChangeCounter()
        let model = RelayBindingModel(
            services: services, tokens: tokens, transport: transport, artifact: artifact,
            variables: ["BACKEND_URL": "https://api.purrdr.test"], now: now)
        model.onServicesChanged = { changes.count += 1 }
        return Parts(model: model, services: services, tokens: tokens, transport: transport, changes: changes)
    }

    /// 已存好 A 帳號的中繼服務與權杖(版本由 `version` 指定)。
    func seeded(version: String = "1.1.0", routes: [String: CloudflareResponse] = routes(deployed: "1.1.0")) -> Parts {
        let parts = makeModel(routes)
        parts.services.upsert(RelayService(accountID: Self.accountID, relayURL: Self.relayURL, version: version, tokenID: "tok-1"))
        try? parts.tokens.setToken("cf-secret", accountID: Self.accountID)
        parts.model.load()
        return parts
    }

    // MARK: - 新增與換權杖

    @Test("貼上權杖後部署:清單多一筆(帳號 ID、網址、版本)、權杖存在該帳號底下、輸入欄清空、通知外部")
    func firstDeployment() async throws {
        let parts = makeModel()
        parts.model.load()
        #expect(parts.model.services.isEmpty)
        parts.model.tokenInput = "  cf-secret \n"
        await parts.model.deploy()

        #expect(parts.model.phase == .done(.deployed))
        #expect(parts.model.services.map(\.accountID) == [Self.accountID])
        #expect(parts.model.services.first?.relayURL == Self.relayURL)
        #expect(parts.model.services.first?.version == "1.1.0")
        #expect(parts.model.services.first?.tokenID == "tok-1")
        #expect(parts.model.services.first?.tokenExpiresAt == Date(timeIntervalSince1970: 1_801_353_600))
        #expect(parts.model.tokenInput.isEmpty)
        #expect(try parts.tokens.token(accountID: Self.accountID) == "cf-secret")
        #expect(parts.model.hasToken(accountID: Self.accountID))
        #expect(parts.changes.count == 1)
        #expect(await parts.transport.requests.first?.headers["Authorization"] == "Bearer cf-secret")
        #expect(await parts.transport.requests.allSatisfy { $0.url.host == "api.cloudflare.com" })
    }

    @Test("一支手機可以有多個中繼服務:另一個帳號的權杖成為另一筆,兩把權杖各自存")
    func severalAccountsOnOnePhone() async throws {
        let parts = makeModel()
        parts.model.load()
        parts.model.tokenInput = "token-a"
        await parts.model.deploy()
        await parts.transport.replace(Self.routes(account: Self.otherAccountID, subdomain: "worksub", tokenID: "tok-2"))
        parts.model.tokenInput = "token-b"
        await parts.model.deploy()

        #expect(parts.model.services.map(\.accountID) == [Self.accountID, Self.otherAccountID])
        #expect(parts.model.services.map(\.relayURL) == [Self.relayURL, Self.relayURLOfOther])
        #expect(try parts.tokens.token(accountID: Self.accountID) == "token-a")
        #expect(try parts.tokens.token(accountID: Self.otherAccountID) == "token-b")
    }

    @Test("換新權杖貼在同一個帳號:取代同一筆、不多一筆,舊權杖換掉")
    func renewingTokenKeepsTheSameService() async throws {
        let parts = seeded()
        await parts.transport.replace(Self.routes(deployed: "1.1.0"))
        parts.model.tokenInput = "cf-renewed"
        await parts.model.deploy()

        #expect(parts.model.services.count == 1)
        #expect(parts.model.services.first?.relayURL == Self.relayURL)
        #expect(try parts.tokens.token(accountID: Self.accountID) == "cf-renewed")
        #expect(parts.model.phase == .done(.alreadyCurrent))
    }

    @Test("權杖看得到多個帳號:請使用者選,選好後部署")
    func choosesAccount() async throws {
        var routes = Self.routes()
        routes["GET \(Self.api)/accounts"] = Self.ok(#"[{"id":"\#(Self.accountID)","name":"Ray"},{"id":"\#(Self.otherAccountID)","name":"Work"}]"#)
        let parts = makeModel(routes)
        parts.model.load()
        parts.model.tokenInput = "t"
        await parts.model.deploy()
        #expect(parts.model.phase == .chooseAccount([CloudflareAccount(id: Self.accountID, name: "Ray"), CloudflareAccount(id: Self.otherAccountID, name: "Work")]))
        #expect(parts.model.services.isEmpty)

        await parts.model.deploy(accountID: Self.accountID)
        #expect(parts.model.phase == .done(.deployed))
        #expect(parts.model.services.map(\.accountID) == [Self.accountID])
    }

    @Test("權杖被 Cloudflare 拒絕:說明問題、不存權杖、不加清單")
    func rejectedToken() async throws {
        var routes = Self.routes()
        routes["GET \(Self.api)/user/tokens/verify"] = CloudflareResponse(status: 401, body: Data(#"{"success":false,"errors":[{"code":1000,"message":"bad"}]}"#.utf8))
        let parts = makeModel(routes)
        parts.model.load()
        parts.model.tokenInput = "bad"
        await parts.model.deploy()

        #expect(parts.model.phase == .problem(.tokenRejected))
        #expect(parts.model.services.isEmpty)
        #expect(try parts.tokens.token(accountID: Self.accountID) == nil)
        #expect(parts.model.tokenInput == "bad")
        #expect(parts.changes.count == 0)
    }

    @Test("沒貼權杖就按部署:請先貼權杖,不連 Cloudflare")
    func missingToken() async throws {
        let parts = makeModel()
        parts.model.load()
        await parts.model.deploy()
        #expect(parts.model.phase == .problem(.tokenMissing))
        #expect(await parts.transport.requests.isEmpty)
    }

    @Test("這個版本沒有打包中繼程式:不呼叫 Cloudflare")
    func missingArtifact() async throws {
        let parts = makeModel(artifact: nil)
        parts.model.load()
        parts.model.tokenInput = "t"
        await parts.model.deploy()
        #expect(parts.model.phase == .problem(.unavailable))
        #expect(await parts.transport.requests.isEmpty)
    }

    @Test("權杖存不進 Keychain:說明問題、清單不新增")
    func saveFailure() async throws {
        let transport = FakeRoutes(Self.routes())
        let services = InMemoryRelayServiceStore()
        let model = RelayBindingModel(
            services: services, tokens: FailingTokenStore(), transport: transport, artifact: try? Self.artifact(),
            variables: ["BACKEND_URL": "https://api.purrdr.test"])
        model.load()
        model.tokenInput = "t"
        await model.deploy()
        #expect(model.phase == .problem(.saveFailed))
        #expect(services.load().isEmpty)
    }

    // MARK: - 與會員無關

    @Test("清單與權杖存在這支手機:重新建立 model(如重開 app、登出再登入)仍在")
    func servicesSurviveRecreatingTheModel() async throws {
        let first = makeModel()
        first.model.load()
        first.model.tokenInput = "cf-secret"
        await first.model.deploy()

        let second = makeModel(services: first.services, tokens: first.tokens)
        second.model.load()

        #expect(second.model.services.map(\.accountID) == [Self.accountID])
        #expect(second.model.hasToken(accountID: Self.accountID))
    }

    // MARK: - 移除與刪除 Worker

    @Test("移除:只刪這支手機該帳號的權杖與清單項目,不呼叫 Cloudflare,其他帳號不動")
    func removeOnlyLocal() async throws {
        let parts = seeded()
        parts.services.upsert(RelayService(accountID: Self.otherAccountID, relayURL: Self.relayURLOfOther, version: "1.1.0", tokenID: "tok-2"))
        try parts.tokens.setToken("token-b", accountID: Self.otherAccountID)
        parts.model.load()
        let changesBefore = parts.changes.count

        await parts.model.remove(accountID: Self.accountID)

        #expect(parts.model.services.map(\.accountID) == [Self.otherAccountID])
        #expect(try parts.tokens.token(accountID: Self.accountID) == nil)
        #expect(try parts.tokens.token(accountID: Self.otherAccountID) == "token-b")
        #expect(parts.model.phase == .removed(accountID: Self.accountID))
        #expect(parts.changes.count == changesBefore + 1)
        #expect(await parts.transport.requests.isEmpty)
    }

    @Test("要求刪除 Worker:先列出這支手機上用它的主機並提醒其他手機,確認前不呼叫 Cloudflare")
    func deletionAsksFirst() async throws {
        let parts = seeded()
        parts.model.hostNamesUsingRelay = { relayURL in relayURL == Self.relayURL ? ["Studio Mac", "Linux box"] : [] }

        parts.model.requestWorkerDeletion(accountID: Self.accountID)

        #expect(parts.model.workerDeletionPrompt == RelayBindingModel.WorkerDeletionPrompt(
            accountID: Self.accountID, relayURL: Self.relayURL, hostNames: ["Studio Mac", "Linux box"]))
        #expect(await parts.transport.requests.isEmpty)
        #expect(parts.model.services.count == 1)

        parts.model.cancelWorkerDeletion()
        #expect(parts.model.workerDeletionPrompt == nil)
        #expect(await parts.transport.requests.isEmpty)
    }

    @Test("確認刪除:用該帳號的權杖刪 Worker,成功後清單與權杖一併移除")
    func confirmedDeletion() async throws {
        let parts = seeded()
        parts.model.requestWorkerDeletion(accountID: Self.accountID)
        await parts.model.confirmWorkerDeletion()

        let sent = await parts.transport.requests
        #expect(sent.map { "\($0.method) \($0.url.absoluteString)" } == ["DELETE \(Self.api)/accounts/\(Self.accountID)/workers/scripts/purrdr-relay?force=true"])
        #expect(sent.first?.headers["Authorization"] == "Bearer cf-secret")
        #expect(parts.model.phase == .workerDeleted(accountID: Self.accountID))
        #expect(parts.model.services.isEmpty)
        #expect(try parts.tokens.token(accountID: Self.accountID) == nil)
        #expect(parts.model.workerDeletionPrompt == nil)
    }

    @Test("刪 Worker 失敗:說明問題,清單與權杖留著")
    func deletionFailureKeepsService() async throws {
        var routes = Self.routes(deployed: "1.1.0")
        routes["DELETE \(Self.api)/accounts/\(Self.accountID)/workers/scripts/purrdr-relay?force=true"] =
            CloudflareResponse(status: 403, body: Data(#"{"success":false,"errors":[{"code":10000,"message":"no"}]}"#.utf8))
        let parts = seeded(routes: routes)
        parts.model.requestWorkerDeletion(accountID: Self.accountID)
        await parts.model.confirmWorkerDeletion()

        #expect(parts.model.phase == .problem(.workerDeleteFailed))
        #expect(parts.model.services.count == 1)
        #expect(try parts.tokens.token(accountID: Self.accountID) == "cf-secret")
    }

    @Test("這支手機沒有該帳號的權杖:不能刪 Worker,請先貼權杖")
    func deletionNeedsToken() async throws {
        let parts = seeded()
        try parts.tokens.setToken(nil, accountID: Self.accountID)
        parts.model.requestWorkerDeletion(accountID: Self.accountID)
        #expect(parts.model.workerDeletionPrompt == nil)
        #expect(parts.model.phase == .problem(.tokenMissing))
    }

    // MARK: - 回前景與更新

    @Test("回前景:有權杖、內建版比已記的新:自動更新該帳號的中繼,清單改記新版")
    func foregroundUpdatesToNewerBundle() async throws {
        let parts = seeded(version: "1.0.0", routes: Self.routes(deployed: "1.0.0"))
        await parts.model.refreshOnForeground()

        let upload = try #require(await parts.transport.requests.first { $0.method == .put })
        #expect(upload.headers["Authorization"] == "Bearer cf-secret")
        #expect(parts.model.services.first?.version == "1.1.0")
        #expect(parts.model.phase == .done(.deployed))
        #expect(parts.model.needsAppUpdate(for: Self.accountID) == false)
    }

    @Test("更新判斷以 Worker 的 /version 為準:清單記的舊、但 Worker 其實已是最新:不上傳,版本修正")
    func foregroundTrustsWorkerVersion() async throws {
        let parts = seeded(version: "1.0.0", routes: Self.routes(deployed: "1.1.0"))
        await parts.model.refreshOnForeground()

        #expect(await parts.transport.requests.contains { $0.method == .put } == false)
        #expect(await parts.transport.requests.contains { $0.url.absoluteString == "https://purrdr-relay.mysub.workers.dev/version" })
        #expect(parts.model.services.first?.version == "1.1.0")
    }

    @Test("已記的版本相同或比內建新:不自動更新、不連 Cloudflare;較新時提示先更新 App")
    func foregroundNeverGoesBackwards() async throws {
        let same = seeded(version: "1.1.0")
        await same.model.refreshOnForeground()
        #expect(await same.transport.requests.isEmpty)
        #expect(same.model.needsAppUpdate(for: Self.accountID) == false)

        let newer = seeded(version: "1.2.0")
        await newer.model.refreshOnForeground()
        #expect(await newer.transport.requests.isEmpty)
        #expect(newer.model.needsAppUpdate(for: Self.accountID))
    }

    @Test("沒有權杖的手機:不連 Cloudflare、不更新,但畫面知道有新版可更新(請貼上權杖)")
    func foregroundWithoutTokenDoesNothing() async throws {
        let parts = seeded(version: "1.0.0")
        try parts.tokens.setToken(nil, accountID: Self.accountID)
        parts.model.load()
        await parts.model.refreshOnForeground()
        #expect(await parts.transport.requests.isEmpty)
        #expect(parts.model.hasToken(accountID: Self.accountID) == false)
        #expect(parts.model.isUpdateAvailable(for: Self.accountID))
        #expect(seeded(version: "1.1.0").model.isUpdateAvailable(for: Self.accountID) == false)
    }

    @Test("沒有打包中繼程式:回前景不更新")
    func foregroundWithoutArtifact() async throws {
        let parts = makeModel(artifact: nil)
        parts.services.upsert(RelayService(accountID: Self.accountID, relayURL: Self.relayURL, version: "1.0.0", tokenID: "t"))
        try parts.tokens.setToken("cf-secret", accountID: Self.accountID)
        parts.model.load()
        await parts.model.refreshOnForeground()
        #expect(await parts.transport.requests.isEmpty)
        #expect(parts.model.needsAppUpdate(for: Self.accountID) == false)
    }

    @Test("使用者正在輸入別的權杖:不拿它自動更新")
    func foregroundSkipsWhileTyping() async throws {
        let parts = seeded(version: "1.0.0", routes: Self.routes(deployed: "1.0.0"))
        parts.model.tokenInput = "half-typed"
        await parts.model.refreshOnForeground()
        #expect(await parts.transport.requests.isEmpty)
    }

    @Test("回前景的更新檢查一分鐘最多一次,但清單每次都重讀本機")
    func foregroundIsThrottled() async throws {
        let clock = ClockBox()
        let parts = makeModel(Self.routes(deployed: "1.0.0"), now: { clock.date })
        parts.services.upsert(RelayService(accountID: Self.accountID, relayURL: Self.relayURL, version: "1.0.0", tokenID: "t"))
        try parts.tokens.setToken("cf-secret", accountID: Self.accountID)
        parts.model.load()

        await parts.model.refreshOnForeground()
        let requestsAfterFirst = await parts.transport.requests.count
        #expect(requestsAfterFirst > 0)

        parts.services.upsert(RelayService(accountID: Self.accountID, relayURL: Self.relayURL, version: "1.0.0", tokenID: "t"))
        await parts.model.refreshOnForeground()
        #expect(await parts.transport.requests.count == requestsAfterFirst)

        clock.date.addTimeInterval(61)
        await parts.model.refreshOnForeground()
        #expect(await parts.transport.requests.count > requestsAfterFirst)
    }

    @Test("使用者明確按「更新」:用該帳號存的權杖,更新那一筆")
    func explicitUpdateUsesStoredToken() async throws {
        let parts = seeded(version: "1.0.0", routes: Self.routes(deployed: "1.0.0"))
        await parts.model.update(accountID: Self.accountID)

        #expect(parts.model.phase == .done(.deployed))
        #expect(parts.model.services.first?.version == "1.1.0")
        #expect(await parts.transport.requests.first?.headers["Authorization"] == "Bearer cf-secret")
    }

    @Test("更新時 Worker 已是更新的版本:清單記 Worker 的版本、提示更新 App")
    func updateRecordsNewerDeployedVersion() async throws {
        let parts = seeded(version: "1.0.0", routes: Self.routes(deployed: "1.2.0"))
        await parts.model.update(accountID: Self.accountID)

        #expect(parts.model.phase == .done(.newerDeployed(deployedVersion: "1.2.0")))
        #expect(parts.model.services.first?.version == "1.2.0")
        #expect(parts.model.needsAppUpdate(for: Self.accountID))
    }
}

final class RelayBindingChangeCounter: @unchecked Sendable {
    var count = 0
}

final class ClockBox {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
}

struct FailingTokenStore: RelayTokenStore {
    struct StoreError: Error {}
    func token(accountID: String) throws -> String? { nil }
    func setToken(_ token: String?, accountID: String) throws { throw StoreError() }
}

actor FakeRoutes: CloudflareTransport {
    private var routes: [String: CloudflareResponse]
    private(set) var requests: [CloudflareRequest] = []
    init(_ routes: [String: CloudflareResponse]) { self.routes = routes }

    /// 換一組回應表(例如換成另一個 Cloudflare 帳號的)。
    func replace(_ newRoutes: [String: CloudflareResponse]) { routes = newRoutes }

    func send(_ request: CloudflareRequest) async throws -> CloudflareResponse {
        requests.append(request)
        guard let response = routes["\(request.method) \(request.url.absoluteString)"] else { throw URLError(.cannotConnectToHost) }
        return response
    }
}
