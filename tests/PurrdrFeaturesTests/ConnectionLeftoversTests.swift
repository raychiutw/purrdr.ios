import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// spec #1260 收尾:替換連線方式時舊權杖的撤銷(限制 A)、刪除整台主機撤銷失敗的標示(限制 B)。
@MainActor
@Suite("連線方式收尾:替換與刪除時的權杖撤銷")
struct ConnectionLeftoversTests {
    typealias Base = ConnectionMethodsModelTests
    let reviews = ConnectionMethodsReviewTests()

    typealias RetireLog = ConnectionMethodsModelTests.RevocationLog

    func sshDraft(host: String, name: String = "Studio") -> HostConnectionDraft {
        HostConnectionDraft(
            name: name,
            connection: .ssh(SSHConnectionDraft(
                settings: .init(
                    endpoint: SSHEndpoint(host: host, port: 22, username: "ray"), herdr: HerdrInstallation(),
                    hostKeyPin: HostEditorModelTests.fingerprint))))
    }

    func flow(_ host: HostConfiguration, target: HostConnectionTarget, https: Bool, log: RetireLog) async -> HostConnectionFlow {
        // 真的 adapter 規則(互斥鍵、沿用判斷),撤銷工作換成記錄;權杖存放與這支流程用的相同,建構時就交給流程(不換實例)。
        log.result = true
        let credentials = ConnectionCredentials(
            store: reviews.tokens, adapters: log.adapters(), executor: reviews.executor, policy: .standard)
        let flow: HostConnectionFlow
        if https {
            flow = await reviews.httpsFlow(existing: host, target: target, connectionCredentials: credentials)
        } else {
            flow = HostConnectionFlow(
                store: reviews.store, existing: host, credentials: HostCredentials(secrets: reviews.secrets),
                hostService: HostServiceAccess(tokens: reviews.tokens), connectionCredentials: credentials, target: target,
                makeChannel: ChannelFactory(await HostEditorModelTests.healthyHost()).make)
        }
        return flow
    }

    @Test("A1:SSH 組改成 HTTPS:舊的橋接權杖請主機撤銷,新權杖存進同一把鍵")
    func sshToHTTPSRetiresBridgeToken() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection)
        try reviews.tokens.setDeviceToken("token-bridge", for: host.id)
        reviews.store.hosts = [host]
        let log = RetireLog()
        let flow = await flow(host, target: .edit(host.currentConnectionID), https: true, log: log)
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Base.address, pairingCode: "K7QM-2XPA"))
        await flow.test(draft)

        _ = try #require(flow.save(draft))

        #expect(log.calls.map(\.token) == ["token-bridge"])
        #expect(log.calls.first?.connection == Base.sshConnection)
        #expect(try reviews.tokens.deviceToken(for: host.id, connection: host.currentConnectionID) == "token-new")
    }

    @Test("A2:SSH 組換了主機位址:舊主機上的權杖請主機撤銷,本機鍵清空")
    func sshAddressChangeRetiresToken() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection)
        try reviews.tokens.setDeviceToken("token-bridge", for: host.id)
        reviews.store.hosts = [host]
        let log = RetireLog()
        let flow = await flow(host, target: .edit(host.currentConnectionID), https: false, log: log)
        let draft = sshDraft(host: "other-mac")
        await flow.test(draft)

        _ = try #require(flow.save(draft))

        #expect(log.calls.map(\.token) == ["token-bridge"])
        #expect(try reviews.tokens.deviceToken(for: host.id) == nil)
    }

    @Test("A3:SSH 組位址沒變(只改名稱):權杖留著、不撤銷")
    func sshSameAddressKeepsToken() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection)
        try reviews.tokens.setDeviceToken("token-bridge", for: host.id)
        reviews.store.hosts = [host]
        let log = RetireLog()
        let flow = await flow(host, target: .edit(host.currentConnectionID), https: false, log: log)
        let draft = sshDraft(host: "studio-mac", name: "Renamed")
        await flow.test(draft)

        _ = try #require(flow.save(draft))

        #expect(log.calls.isEmpty)
        #expect(try reviews.tokens.deviceToken(for: host.id) == "token-bridge")
    }

    @Test("A4:HTTPS 組改成 SSH:舊權杖經 ConnectionCredentials 退役(不是只在流程內撤銷)")
    func httpsToSSHRetiresThroughHook() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection).addingConnection(.https(Base.address))
        let httpsID = host.connections[1].id
        try reviews.tokens.setDeviceToken("token-https", for: host.id, connection: httpsID)
        reviews.store.hosts = [host]
        let log = RetireLog()
        let flow = await flow(host, target: .edit(httpsID), https: false, log: log)
        let draft = sshDraft(host: "studio-mac")
        await flow.test(draft)

        _ = try #require(flow.save(draft))

        #expect(log.calls.map(\.token) == ["token-https"])
        #expect(log.calls.first?.connection == .https(Base.address))
    }

    @Test("A5:HostsModel 的可能孤兒裝置來自 ConnectionCredentials:撤銷失敗才標;成功不標")
    func hostsModelMarksOrphanOnlyOnFailure() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection)
        let model = reviews.makeModel(host)
        let slot = ConnectionSlot(host: host.id, connection: host.currentConnectionID)
        reviews.revoked.result = true
        model.connectionCredentials.retire(
            .discarded(token: "t1", slot: slot, via: host.connection, attachments: .none, isPendingApproval: false, reason: .replaced))
        await reviews.executor.runAll()
        #expect(!model.possibleOrphanDevices.contains(host.id))

        reviews.revoked.result = false
        model.connectionCredentials.retire(
            .discarded(token: "t2", slot: slot, via: host.connection, attachments: .none, isPendingApproval: false, reason: .replaced))
        await reviews.executor.runAll()

        #expect(model.possibleOrphanDevices.contains(host.id))
        #expect(reviews.revoked.calls.map(\.token) == ["t1", "t2"])
    }

    @Test("A6:編輯器由 HostsModel 建立時共用它的憑證生命週期")
    func editorIsWiredToHostsModel() async throws {
        let host = HostConfiguration(name: "Studio", connection: Base.sshConnection)
        let model = reviews.makeModel(host)

        let editor = model.screens.makeEditor(editing: host, connectionTarget: .edit(host.currentConnectionID))

        #expect(editor.usesCredentials(of: model))
    }

    @Test("B1:刪除整台主機時其他組撤銷失敗:有一次性提示,關閉後消失")
    func deletingHostWithFailedRevocationRaisesNotice() async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(Base.address))
            .addingConnection(.https(Base.otherAddress))
        try reviews.tokens.setDeviceToken("token-2", for: host.id, connection: host.connections[1].id)
        let model = reviews.makeModel(host)
        reviews.revoked.result = false

        _ = try await model.delete(host.id)
        await reviews.executor.runAll()

        #expect(model.hasUnrevokedRemovedHost)
        model.dismissUnrevokedRemovedHostNotice()
        #expect(!model.hasUnrevokedRemovedHost)
    }

    @Test("B2:撤銷成功時不出現提示")
    func deletingHostWithSuccessfulRevocationRaisesNothing() async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(Base.address))
            .addingConnection(.https(Base.otherAddress))
        try reviews.tokens.setDeviceToken("token-2", for: host.id, connection: host.connections[1].id)
        let model = reviews.makeModel(host)
        reviews.revoked.result = true

        _ = try await model.delete(host.id)
        await reviews.executor.runAll()

        #expect(!model.hasUnrevokedRemovedHost)
    }
}
