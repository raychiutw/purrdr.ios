import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

private struct PairOnlyHTTP: HostServiceHTTPSending {
    let host = PairingHostSide()
    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        guard let response = host.respond(to: url, body: body, deviceToken: "token-new") else { throw HostServiceError.unexpectedResponse }
        return response
    }
    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        try await post(url, bearerToken: bearerToken, body: nil)
    }
}

/// HTTPS 主機身分釘選(purrdr.ios#903):第一次配對記下公鑰,之後不符擋下並走「主機身分變了」畫面。
@MainActor
@Suite("HTTPS 主機身分釘選:連線流程")
struct HostConnectionFlowIdentityPinTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!

    private func flow(
        store: MemoryHostStore, existing: HostConfiguration? = nil, identity: HostIdentityFixture?, tokens: InMemoryDeviceTokenStore = InMemoryDeviceTokenStore()
    ) async -> HostConnectionFlow {
        let provider: (@Sendable (String?) -> HostServiceProtocol.HostIdentity?)? = identity.map { fixture in
            { @Sendable (challenge: String?) -> HostServiceProtocol.HostIdentity? in fixture.identity(challenge: challenge) }
        }
        let service = await InMemoryHostService.serving(
            recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")], hostIdentity: provider)
        let access = HostServiceAccess.ungated(tokens: tokens, pairing: HostServicePairing.untimed(http: PairOnlyHTTP()), deviceName: "iPhone") { _, _ in
            service.connection()
        }
        return HostConnectionFlow(
            store: store, existing: existing, credentials: HostCredentials(), hostService: access, makeChannel: ChannelFactory().make,
            sleep: approvalPollsImmediately)
    }

    @Test("第一次配對:驗過簽章後記下公鑰指紋,儲存的主機帶著它")
    func firstPairingRemembersIdentity() async throws {
        let fixture = HostIdentityFixture()
        let store = MemoryHostStore()
        let flow = await flow(store: store, identity: fixture)
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Self.address, pairingCode: "K7QM-2XPA"))

        await flow.test(draft)
        guard case .connected = flow.phase else {
            Issue.record("沒有連上:\(flow.phase)")
            return
        }
        let saved = try #require(flow.save(draft))

        #expect(saved.currentIdentityPin == fixture.fingerprint)
        #expect(store.hosts.first?.currentIdentityPin == fixture.fingerprint)
    }

    @Test("已記下的主機換了身分:擋下,出示「主機身分變了」並帶兩個指紋;不能儲存")
    func changedIdentityIsBlocked() async throws {
        let pinned = HostIdentityFixture()
        let impostor = HostIdentityFixture()
        let tokens = InMemoryDeviceTokenStore()
        var existing = HostConfiguration(name: "Studio", hostService: Self.address)
        existing = existing.settingIdentityPin(pinned.fingerprint, for: existing.currentConnectionID)
        try tokens.setDeviceToken("token-ok", for: existing.id)
        let store = MemoryHostStore()
        let flow = await flow(store: store, existing: existing, identity: impostor, tokens: tokens)
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Self.address, pairingCode: nil))

        await flow.test(draft)

        #expect(flow.phase == .hostKeyChanged(presented: impostor.fingerprint, pinned: pinned.fingerprint))
        #expect(flow.save(draft) == nil)
        #expect(store.hosts.isEmpty)
    }

    @Test("簽章被竄改:連線測試失敗,不記下任何身分")
    func forgedSignatureFails() async throws {
        let store = MemoryHostStore()
        let flow = await flow(store: store, identity: HostIdentityFixture(tampersSignature: true))
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Self.address, pairingCode: "K7QM-2XPA"))

        await flow.test(draft)

        guard case .failed = flow.phase else {
            Issue.record("應該失敗:\(flow.phase)")
            return
        }
        #expect(flow.save(draft) == nil)
    }

    @Test("主機不支援身分(舊版主機服務):維持現狀,可以儲存、沒有 pin")
    func unsupportedHostKeepsWorking() async throws {
        let store = MemoryHostStore()
        let flow = await flow(store: store, identity: nil)
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Self.address, pairingCode: "K7QM-2XPA"))

        await flow.test(draft)
        guard case .connected = flow.phase else {
            Issue.record("沒有連上:\(flow.phase)")
            return
        }
        let saved = try #require(flow.save(draft))

        #expect(saved.currentIdentityPin == nil)
    }

    @Test("同一台主機位址沒變、重新編輯:沿用記下的指紋")
    func editingKeepsPin() async throws {
        let fixture = HostIdentityFixture()
        let tokens = InMemoryDeviceTokenStore()
        var existing = HostConfiguration(name: "Studio", hostService: Self.address)
        existing = existing.settingIdentityPin(fixture.fingerprint, for: existing.currentConnectionID)
        try tokens.setDeviceToken("token-ok", for: existing.id)
        let flow = await flow(store: MemoryHostStore(), existing: existing, identity: fixture, tokens: tokens)
        let draft = HostConnectionDraft(name: "Renamed", connection: .https(Self.address, pairingCode: nil))

        await flow.test(draft)
        let saved = try #require(flow.save(draft))

        #expect(saved.currentIdentityPin == fixture.fingerprint)
    }
}
