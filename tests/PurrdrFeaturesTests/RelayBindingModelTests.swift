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

    static let otherAccountID = "ffffffffffffffffffffffffffffffff"

    static func routes(account: String = accountID) -> [String: RelayDeployResponse] {
        let base = "\(api)/accounts/\(account)"
        return [
            "GET \(api)/user/tokens/verify": ok(#"{"id":"tok-1","status":"active","expires_on":"2027-01-31T00:00:00Z"}"#),
            "GET \(api)/accounts": ok(#"[{"id":"\#(account)","name":"Ray"}]"#),
            "GET \(base)/workers/subdomain": ok(#"{"subdomain":"mysub"}"#),
            "GET \(base)/workers/scripts": ok("[]"),
            "PUT \(base)/workers/scripts/purrdr-relay": ok(#"{"id":"purrdr-relay"}"#),
            "POST \(base)/workers/scripts/purrdr-relay/subdomain": ok(#"{"enabled":true}"#),
            "DELETE \(base)/workers/scripts/purrdr-relay?force=true": ok(#"{"id":"purrdr-relay"}"#),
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
        artifact: RelayArtifact? = try? artifact(), now: @escaping @MainActor () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) }
    ) -> (RelayBindingModel, FakeBinding, InMemoryRelayTokenStore, FakeRoutes) {
        let transport = FakeRoutes(routes)
        let model = RelayBindingModel(
            backend: backend, tokens: tokens, transport: transport, artifact: artifact, backendURL: "https://api.purrdr.test/",
            deviceID: { "device-1" }, deviceName: { $0 == "device-9" ? "Studio iPad" : nil }, now: now)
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

    @Test("後台的綁定狀態讀不到:不部署、不連 Cloudflare;讀得到之後才部署")
    func deployWaitsForBindingToBeRead() async throws {
        let (model, backend, _, transport) = makeModel()
        await backend.setLoadError(BackendError.unreachable)
        await model.load(for: Self.memberA)
        #expect(model.loadFailed)
        model.tokenInput = "t"
        await model.deploy()

        #expect(model.phase == .problem(.bindingUnavailable))
        #expect(await transport.requests.isEmpty)
        #expect(model.tokenInput == "t")

        await backend.setLoadError(nil)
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

    // MARK: - 換帳號與解綁(#1314)

    /// 已用 A 帳號綁定好、權杖存在這支手機的模型。
    func boundModel(shared: Bool = false, routes: [String: RelayDeployResponse] = routes()) async -> (RelayBindingModel, FakeBinding, InMemoryRelayTokenStore, FakeRoutes) {
        let made = makeModel(routes)
        await made.0.load(for: Self.memberA)
        made.0.tokenInput = "cf-secret"
        await made.0.deploy()
        if shared { await made.1.setShared(true) }
        await made.0.load(for: Self.memberA)
        return made
    }

    @Test("權杖屬於另一個帳號:先要確認,確認前不寫 Cloudflare、後台維持原綁定")
    func switchNeedsConfirmation() async throws {
        let (model, backend, _, transport) = await boundModel()
        let requestsBefore = await transport.requests.count
        await transport.replace(Self.routes(account: Self.otherAccountID))
        model.tokenInput = "token-of-other-account"
        await model.deploy()

        #expect(model.phase == .confirmSwitch(accountID: Self.otherAccountID))
        #expect(await transport.requests.dropFirst(requestsBefore).contains { $0.method == "PUT" || $0.method == "POST" } == false)
        #expect(await backend.currentBinding?.accountID == Self.accountID)
    }

    @Test("確認換帳號:中繼搬到新帳號、後台改記新帳號,並記下舊帳號讓畫面提示自己刪舊 Worker")
    func confirmedSwitchMovesRelay() async throws {
        let (model, backend, tokens, transport) = await boundModel()
        await transport.replace(Self.routes(account: Self.otherAccountID))
        model.tokenInput = "token-of-other-account"
        await model.deploy()
        await model.confirmSwitch()

        #expect(model.phase == .done(.deployed))
        #expect(model.switchedFromAccountID == Self.accountID)
        #expect(await backend.currentBinding?.accountID == Self.otherAccountID)
        #expect(try tokens.token(memberID: "member-a") == "token-of-other-account")
        #expect(await transport.requests.contains { $0.method == "DELETE" } == false)
    }

    @Test("取消換帳號:回到原狀,不存新權杖")
    func cancelledSwitchChangesNothing() async throws {
        let (model, _, tokens, transport) = await boundModel()
        await transport.replace(Self.routes(account: Self.otherAccountID))
        model.tokenInput = "token-of-other-account"
        await model.deploy()
        model.cancelSwitch()

        #expect(model.phase == .idle)
        #expect(model.tokenInput.isEmpty)
        #expect(try tokens.token(memberID: "member-a") == "cf-secret")
    }

    @Test("解綁(有權杖、沒有其他會員):預設一併刪除 Worker,清掉綁定與這支手機的權杖")
    func unbindDeletesWorkerByDefault() async throws {
        let (model, backend, tokens, transport) = await boundModel()
        #expect(model.canOfferWorkerDeletion)
        #expect(model.deleteWorkerOnUnbind)
        await model.unbind()

        #expect(model.phase == .unbound(workerDeleted: true))
        #expect(model.binding == nil)
        #expect(model.hasStoredToken == false)
        #expect(try tokens.token(memberID: "member-a") == nil)
        #expect(await backend.currentBinding == nil)
        #expect(await transport.requests.contains { $0.method == "DELETE" })
    }

    @Test("解綁成功:立刻通知外部(清掉到期通知);失敗時不通知")
    func unbindNotifiesOnlyOnSuccess() async throws {
        let (model, backend, _, _) = await boundModel()
        var notifiedCount = 0
        model.onUnbound = { notifiedCount += 1 }
        await backend.setUnbindError(BackendError.unreachable)
        await model.unbind()
        #expect(notifiedCount == 0)
        await backend.setUnbindError(nil)
        await model.unbind()
        #expect(notifiedCount == 1)
    }

    @Test("解綁時取消勾選刪除:Worker 留著,權杖仍從手機移除")
    func unbindKeepingWorker() async throws {
        let (model, _, tokens, transport) = await boundModel()
        model.deleteWorkerOnUnbind = false
        await model.unbind()

        #expect(model.phase == .unbound(workerDeleted: false))
        #expect(try tokens.token(memberID: "member-a") == nil)
        #expect(await transport.requests.contains { $0.method == "DELETE" } == false)
    }

    @Test("其他會員也綁在這個帳號:不提供刪除、解綁時不刪 Worker")
    func sharedAccountDoesNotOfferDeletion() async throws {
        let (model, _, _, transport) = await boundModel(shared: true)
        #expect(model.canOfferWorkerDeletion == false)
        await model.unbind()

        #expect(model.phase == .unbound(workerDeleted: false))
        #expect(await transport.requests.contains { $0.method == "DELETE" } == false)
    }

    @Test("沒有權杖的手機也能解綁:不提供刪除、不呼叫 Cloudflare,不需要權杖")
    func unbindWithoutToken() async throws {
        let binding = RelayBinding(accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-9")
        let (model, backend, _, transport) = makeModel(backend: FakeBinding(binding: binding))
        await model.load(for: Self.memberA)
        #expect(model.hasStoredToken == false)
        #expect(model.canOfferWorkerDeletion == false)
        await model.unbind()

        #expect(model.phase == .unbound(workerDeleted: false))
        #expect(await backend.currentBinding == nil)
        #expect(await transport.requests.isEmpty)
    }

    @Test("刪 Worker 失敗:說明問題、仍是綁定狀態、權杖留著,可取消勾選重試")
    func workerDeletionFailureKeepsBinding() async throws {
        var routes = Self.routes()
        routes["DELETE \(Self.base)/workers/scripts/purrdr-relay?force=true"] = RelayDeployResponse(status: 403, body: Data(#"{"success":false,"errors":[{"code":10000,"message":"no"}]}"#.utf8))
        let (model, backend, tokens, _) = await boundModel(routes: routes)
        await model.unbind()

        #expect(model.phase == .problem(.workerDeleteFailed))
        #expect(await backend.currentBinding != nil)
        #expect(try tokens.token(memberID: "member-a") == "cf-secret")

        model.deleteWorkerOnUnbind = false
        await model.unbind()
        #expect(model.phase == .unbound(workerDeleted: false))
    }

    @Test("後台解綁失敗:說明問題、權杖留著")
    func backendUnbindFailureKeepsToken() async throws {
        let (model, backend, tokens, _) = await boundModel()
        await backend.setUnbindError(BackendError.unreachable)
        await model.unbind()

        #expect(model.phase == .problem(.unbindFailed))
        #expect(model.binding != nil)
        #expect(try tokens.token(memberID: "member-a") == "cf-secret")
    }

    @Test("別支手機已解綁:回前景重讀發現後台沒有綁定,自動刪掉這支手機的權杖並提示")
    func unboundElsewhereDeletesLocalToken() async throws {
        let (model, backend, tokens, _) = await boundModel()
        await backend.forgetBinding()
        await model.load(for: Self.memberA)

        #expect(model.hasStoredToken == false)
        #expect(try tokens.token(memberID: "member-a") == nil)
        #expect(model.unboundElsewhere)
    }

    @Test("讀不到後台:不能當成已解綁,權杖不刪")
    func loadFailureKeepsToken() async throws {
        let (model, backend, tokens, _) = await boundModel()
        await backend.setLoadError(BackendError.unreachable)
        await model.load(for: Self.memberA)

        #expect(model.loadFailed)
        #expect(try tokens.token(memberID: "member-a") == "cf-secret")
        #expect(model.unboundElsewhere == false)
    }

    @Test("回前景:已綁定時重讀後台,而且一分鐘內不重複讀")
    func foregroundRefreshIsThrottledWhenBound() async throws {
        let clock = ClockBox()
        let binding = RelayBinding(accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-9")
        let (model, backend, _, _) = makeModel(backend: FakeBinding(binding: binding), now: { clock.date })
        await model.load(for: Self.memberA)
        let readsAfterLoad = await backend.readCount

        await model.refreshOnForeground(for: Self.memberA)
        let readsAfterFirst = await backend.readCount
        #expect(readsAfterFirst == readsAfterLoad + 1)
        await model.refreshOnForeground(for: Self.memberA)
        #expect(await backend.readCount == readsAfterFirst)
        clock.date.addTimeInterval(61)
        await model.refreshOnForeground(for: Self.memberA)
        #expect(await backend.readCount == readsAfterFirst + 1)
    }

    @Test("回前景:讀過、沒綁定、也沒權杖也重讀(別支手機綁定後這支才看得到),一分鐘最多一次")
    func foregroundRereadsWhenUnboundAndNoToken() async throws {
        let clock = ClockBox()
        let (model, backend, _, _) = makeModel(now: { clock.date })
        await model.load(for: Self.memberA)
        let readsAfterLoad = await backend.readCount

        await model.refreshOnForeground(for: Self.memberA)
        #expect(await backend.readCount == readsAfterLoad + 1)
        await model.refreshOnForeground(for: Self.memberA)
        #expect(await backend.readCount == readsAfterLoad + 1)

        let binding = RelayBinding(accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-9")
        try await backend.bindRelay(accountID: binding.accountID, relayURL: binding.relayURL, relayVersion: "1.1.0", deviceID: "device-9")
        clock.date.addTimeInterval(61)
        await model.refreshOnForeground(for: Self.memberA)
        #expect(model.binding == binding)
        #expect(model.hasStoredToken == false)
    }

    @Test("回前景:還沒讀過綁定(別支手機綁的、這支沒有權杖)也讀一次,中繼模式選項才出得來")
    func foregroundLoadsBindingOnceEvenWithoutToken() async throws {
        let binding = RelayBinding(accountID: Self.accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-9")
        let (model, backend, _, _) = makeModel(backend: FakeBinding(binding: binding))
        await model.refreshOnForeground(for: Self.memberA)

        #expect(model.binding == binding)
        #expect(model.hasStoredToken == false)
        #expect(await backend.readCount == 1)
    }

    // MARK: - 只往新版更新與需要更新(#1312)

    static let relayHost = "https://purrdr-relay.mysub.workers.dev"

    /// 已部署 `deployed` 版中繼的回應表(Worker 存在、`/version` 回 `deployed`)。
    static func routes(deployed: String) -> [String: RelayDeployResponse] {
        var table = routes()
        table["GET \(base)/workers/scripts"] = ok(#"[{"id":"purrdr-relay"}]"#)
        table["GET \(relayHost)/version"] = RelayDeployResponse(status: 200, body: Data(#"{"version":"\#(deployed)"}"#.utf8))
        return table
    }

    static func deployedBinding(version: String, updateRequired: Bool) -> RelayBinding {
        RelayBinding(
            accountID: accountID, relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: version, updatedDeviceID: "device-9",
            updateRequired: updateRequired, minRelayVersion: updateRequired ? "1.1.0" : nil)
    }

    func updateModel(
        deployed: String, updateRequired: Bool, token: String? = "cf-secret"
    ) throws -> (RelayBindingModel, FakeBinding, FakeRoutes) {
        let tokens = InMemoryRelayTokenStore()
        if let token { try tokens.setToken(token, memberID: "member-a") }
        let made = makeModel(
            Self.routes(deployed: deployed), backend: FakeBinding(binding: Self.deployedBinding(version: deployed, updateRequired: updateRequired)),
            tokens: tokens)
        return (made.0, made.1, made.3)
    }

    @Test("回前景:有權杖、打包版比已部署的新:自動更新中繼,後台改記新版")
    func foregroundUpdatesToNewerBundle() async throws {
        let (model, backend, transport) = try updateModel(deployed: "1.0.0", updateRequired: true)
        await model.load(for: Self.memberA)
        await model.refreshOnForeground(for: Self.memberA)

        #expect(await transport.requests.contains { $0.method == "PUT" })
        #expect(await backend.currentBinding?.relayVersion == "1.1.0")
        #expect(model.phase == .done(.deployed))
        #expect(model.needsAppUpdate == false)
    }

    @Test("後台沒標註需要更新、但打包版較新:有權杖也自動更新")
    func foregroundUpdatesWithoutServerFlag() async throws {
        let (model, backend, transport) = try updateModel(deployed: "1.0.0", updateRequired: false)
        await model.load(for: Self.memberA)
        await model.refreshOnForeground(for: Self.memberA)

        #expect(await transport.requests.contains { $0.method == "PUT" })
        #expect(await backend.currentBinding?.relayVersion == "1.1.0")
    }

    @Test("已部署的版本相同或比打包版新:不自動更新;需要更新時改提示更新 App")
    func foregroundNeverGoesBackwards() async throws {
        let (sameModel, _, sameTransport) = try updateModel(deployed: "1.1.0", updateRequired: false)
        await sameModel.load(for: Self.memberA)
        await sameModel.refreshOnForeground(for: Self.memberA)
        #expect(await sameTransport.requests.isEmpty)
        #expect(sameModel.needsAppUpdate == false)

        let (newerModel, newerBackend, newerTransport) = try updateModel(deployed: "1.2.0", updateRequired: true)
        await newerModel.load(for: Self.memberA)
        await newerModel.refreshOnForeground(for: Self.memberA)
        #expect(await newerTransport.requests.isEmpty)
        #expect(await newerBackend.currentBinding?.relayVersion == "1.2.0")
        #expect(newerModel.needsAppUpdate)
    }

    @Test("沒有權杖的手機:不連 Cloudflare;後台標註需要更新時不是「要更新 App」,而是請貼上權杖")
    func noTokenDoesNotAutoUpdate() async throws {
        let (model, _, transport) = try updateModel(deployed: "1.0.0", updateRequired: true, token: nil)
        await model.load(for: Self.memberA)
        await model.refreshOnForeground(for: Self.memberA)

        #expect(await transport.requests.isEmpty)
        #expect(model.binding?.updateRequired == true)
        #expect(model.needsAppUpdate == false)
    }

    @Test("沒部署(已是最新)時不改「上次更新的裝置」")
    func upToDateDeployDoesNotChangeUpdatedDevice() async throws {
        let (model, backend, transport) = try updateModel(deployed: "1.1.0", updateRequired: false)
        await model.load(for: Self.memberA)
        await model.deploy()

        #expect(model.phase == .done(.alreadyCurrent))
        #expect(await transport.requests.contains { $0.method == "PUT" } == false)
        #expect(await backend.currentBinding?.updatedDeviceID == "device-9")
    }

    @Test("領憑證標註需要更新、之後檢查發現已是最新:清掉提示,以後台重讀的為準")
    func alreadyCurrentClearsTicketUpdateHint() async throws {
        let (model, _, _) = try updateModel(deployed: "1.1.0", updateRequired: false)
        await model.load(for: Self.memberA)
        await model.noteTicketUpdateRequired(for: Self.memberA)
        #expect(model.ticketReportedUpdateRequired)

        await model.deploy()

        #expect(model.phase == .done(.alreadyCurrent))
        #expect(model.ticketReportedUpdateRequired == false)
        #expect(model.needsAppUpdate == false)
    }

    @Test("使用者正在輸入別的權杖:不拿它自動更新")
    func typedTokenIsNotUsedForAutoUpdate() async throws {
        let (model, _, transport) = try updateModel(deployed: "1.0.0", updateRequired: true)
        await model.load(for: Self.memberA)
        model.tokenInput = "half-typed"
        await model.refreshOnForeground(for: Self.memberA)

        #expect(await transport.requests.isEmpty)
    }

    @Test("領憑證時後台標註需要更新:有權杖且打包版較新就自動更新")
    func ticketSignalTriggersUpdate() async throws {
        let (model, backend, transport) = try updateModel(deployed: "1.0.0", updateRequired: false)
        await model.load(for: Self.memberA)
        await model.noteTicketUpdateRequired(for: Self.memberA)

        #expect(await transport.requests.contains { $0.method == "PUT" })
        #expect(await backend.currentBinding?.relayVersion == "1.1.0")
        #expect(model.needsAppUpdate == false)
    }

    @Test("領憑證時後台標註需要更新、但打包版沒有比較新:顯示需要更新 App,不部署")
    func ticketSignalWithoutNewerBundleNeedsAppUpdate() async throws {
        let (model, _, transport) = try updateModel(deployed: "1.1.0", updateRequired: false)
        await model.load(for: Self.memberA)
        #expect(model.needsAppUpdate == false)
        await model.noteTicketUpdateRequired(for: Self.memberA)

        #expect(await transport.requests.isEmpty)
        #expect(model.needsAppUpdate)
    }

    @Test("換登入其他會員:清掉上一位會員的需要更新標註")
    func ticketSignalIsPerMember() async throws {
        let (model, _, _) = try updateModel(deployed: "1.1.0", updateRequired: false)
        await model.load(for: Self.memberA)
        await model.noteTicketUpdateRequired(for: Self.memberA)
        #expect(model.needsAppUpdate)
        await model.load(for: Self.memberB)
        #expect(model.needsAppUpdate == false)
    }

    @Test("登出:刪掉該會員在這支手機的權杖,不動其他會員的")
    func signOutDeletesThisMembersToken() async throws {
        let (model, _, tokens, _) = await boundModel()
        try tokens.setToken("token-of-b", memberID: "member-b")
        model.forgetToken(memberID: "member-a")

        #expect(try tokens.token(memberID: "member-a") == nil)
        #expect(try tokens.token(memberID: "member-b") == "token-of-b")
        #expect(model.hasStoredToken == false)
    }
}

final class ClockBox {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
}

actor FakeRoutes: RelayDeployTransport {
    private var routes: [String: RelayDeployResponse]
    private(set) var requests: [RelayDeployRequest] = []
    init(_ routes: [String: RelayDeployResponse]) { self.routes = routes }

    /// 換一組回應表(例如換成另一個 Cloudflare 帳號的)。
    func replace(_ newRoutes: [String: RelayDeployResponse]) { routes = newRoutes }

    func send(_ request: RelayDeployRequest) async throws -> RelayDeployResponse {
        requests.append(request)
        guard let response = routes["\(request.method) \(request.url.absoluteString)"] else { throw URLError(.cannotConnectToHost) }
        return response
    }
}

/// 綁定後 `relayBinding()` 回剛綁定的資料;解綁後回 `nil`。
actor FakeBinding: RelayBindingBackend {
    private var binding: RelayBinding?
    private var bindError: (any Error)?
    private var unbindError: (any Error)?
    private var loadError: (any Error)?
    private(set) var readCount = 0
    init(binding: RelayBinding? = nil, bindError: (any Error)? = nil) {
        self.binding = binding
        self.bindError = bindError
    }

    var currentBinding: RelayBinding? { binding }
    func forgetBinding() { binding = nil }
    func setBindError(_ error: (any Error)?) { bindError = error }
    func setUnbindError(_ error: (any Error)?) { unbindError = error }
    func setLoadError(_ error: (any Error)?) { loadError = error }
    func setShared(_ shared: Bool) { binding?.sharedWithOtherMembers = shared }

    func relayBinding() async throws -> RelayBinding? {
        readCount += 1
        if let loadError { throw loadError }
        return binding
    }

    func bindRelay(accountID: String, relayURL: String, relayVersion: String, deviceID: String) async throws {
        if let bindError { throw bindError }
        binding = RelayBinding(accountID: accountID, relayURL: relayURL, relayVersion: relayVersion, updatedDeviceID: deviceID)
    }

    func reportRelayToken(tokenID: String, expiresAt: Date?, deviceID: String) async throws {
        binding?.tokens = [RelayBindingToken(tokenID: tokenID, expiresAt: expiresAt, deviceID: deviceID)]
    }

    func unbindRelay() async throws {
        if let unbindError { throw unbindError }
        binding = nil
    }
}
