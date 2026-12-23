import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 配對時看到的 TLS 憑證不被系統信任、又沒有 QR 帶來的指紋的替身:記下每次配對請求帶的指紋與探測次數。
private final class PresentingHTTP: HostServiceHTTPSending {
    private let presentation: TLSPresentation
    let host = PairingHostSide()
    private let recorded = Mutex((pairPins: [TLSKeyFingerprint?](), probes: 0))

    init(_ presentation: TLSPresentation) { self.presentation = presentation }

    var pairPins: [TLSKeyFingerprint?] { recorded.withLock { $0.pairPins } }
    var probes: Int { recorded.withLock { $0.probes } }

    func presentedTLS(of url: URL) async -> TLSPresentation {
        recorded.withLock { $0.probes += 1 }
        return presentation
    }

    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        try await post(url, bearerToken: bearerToken, body: body, tlsPin: nil)
    }

    func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        if url.path() == "/v1/pair" { recorded.withLock { $0.pairPins.append(tlsPin) } }
        guard let response = host.respond(to: url, body: body, tlsPin: tlsPin, deviceToken: "token-new") else { throw HostServiceError.unexpectedResponse }
        return response
    }

    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        try await get(url, bearerToken: bearerToken, tlsPin: nil)
    }

    func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try await post(url, bearerToken: bearerToken, body: nil, tlsPin: tlsPin)
    }
}

/// 手動輸入位址配對(沒有 QR 的 `tf`,purrdr.ios#1569、purrdr.host#420):憑證不被系統信任時先讓使用者確認主機出示的 TLS 指紋(比照 SSH 第一次連線),
/// 確認後釘在那組連線方式上;拒絕就不配對、不儲存。
@MainActor
@Suite("手動配對:確認 TLS 指紋")
struct HostConnectionFlowTLSConfirmTests {
    static let address = HostServiceAddress("https://203.0.113.5:47821")!
    static let presented = TLSKeyFingerprint(base64URL: "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")!

    private func flow(http: PresentingHTTP, store: MemoryHostStore, addresses: Addresses = Addresses()) async -> HostConnectionFlow {
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let access = HostServiceAccess.ungated(pairing: HostServicePairing.untimed(http: http), deviceName: "iPhone") { address, _ in
            addresses.append(address)
            return service.connection()
        }
        return HostConnectionFlow(
            store: store, credentials: HostCredentials(), hostService: access, makeChannel: ChannelFactory().make, sleep: approvalPollsImmediately)
    }

    private final class Addresses: @unchecked Sendable {
        private let list = Mutex([HostServiceAddress]())
        func append(_ address: HostServiceAddress) { list.withLock { $0.append(address) } }
        var all: [HostServiceAddress] { list.withLock { $0 } }
    }

    private static func draft(_ address: HostServiceAddress = address, code: String? = "K7QM-2XPA") -> HostConnectionDraft {
        HostConnectionDraft(name: "Studio", connection: .https(address, pairingCode: code))
    }

    @Test("憑證不被系統信任:停在指紋確認,還沒配對(配對碼不送給未確認的伺服器),也不能儲存")
    func untrustedCertificateAsksBeforePairing() async {
        let http = PresentingHTTP(.untrusted(Self.presented))
        let store = MemoryHostStore()
        let flow = await flow(http: http, store: store)
        let draft = Self.draft()

        await flow.test(draft)

        #expect(flow.phase == .confirmTLSFingerprint(Self.presented))
        #expect(http.pairPins.isEmpty)
        #expect(!flow.canSave(draft))
        #expect(store.hosts.isEmpty)
    }

    @Test("使用者確認:以那把指紋釘選配對與連線,儲存的連線方式帶著指紋")
    func acceptingPinsFingerprintOnTheConnection() async throws {
        let http = PresentingHTTP(.untrusted(Self.presented))
        let store = MemoryHostStore()
        let addresses = Addresses()
        let flow = await flow(http: http, store: store, addresses: addresses)
        let draft = Self.draft()
        await flow.test(draft)

        #expect(flow.trustPresentedTLSFingerprint(for: draft))
        await flow.test(draft)

        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
        #expect(http.pairPins == [Self.presented])
        #expect(addresses.all.allSatisfy { $0.tlsPin == Self.presented })
        let saved = try #require(flow.save(draft))
        #expect(saved.connections.first?.connection.hostService?.tlsPin == Self.presented)
        #expect(store.hosts.first?.connections.first?.connection.hostService?.tlsPin == Self.presented)
    }

    @Test("使用者拒絕:回到編輯,不配對、不儲存;再測一次會重新詢問")
    func decliningPairsAndSavesNothing() async {
        let http = PresentingHTTP(.untrusted(Self.presented))
        let store = MemoryHostStore()
        let flow = await flow(http: http, store: store)
        let draft = Self.draft()
        await flow.test(draft)

        flow.declinePresentedTLSFingerprint()

        #expect(flow.phase == .editing)
        #expect(http.pairPins.isEmpty)
        #expect(flow.save(draft) == nil)
        #expect(store.hosts.isEmpty)
        await flow.test(draft)
        #expect(flow.phase == .confirmTLSFingerprint(Self.presented))
    }

    @Test("系統信任的憑證(公共 CA):不出現確認,直接配對、儲存的位址沒有指紋")
    func systemTrustedCertificateShowsNoConfirmation() async throws {
        let http = PresentingHTTP(.trusted)
        let flow = await flow(http: http, store: MemoryHostStore())
        let draft = Self.draft(HostServiceAddress("studio.tail1234.ts.net")!)

        await flow.test(draft)

        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
        #expect(http.pairPins == [nil])
        let saved = try #require(flow.save(draft))
        #expect(saved.connections.first?.connection.hostService?.tlsPin == nil)
    }

    @Test("QR 已帶指紋:不再探測、不問使用者,直接用那把指紋配對")
    func scannedFingerprintSkipsConfirmation() async {
        let http = PresentingHTTP(.untrusted(TLSKeyFingerprint(digest: Data(repeating: 7, count: 32))!))
        let flow = await flow(http: http, store: MemoryHostStore())
        var pinned = Self.address
        pinned.tlsPin = Self.presented

        await flow.test(Self.draft(pinned))

        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
        #expect(http.probes == 0)
        #expect(http.pairPins == [Self.presented])
    }

    @Test("沒有配對碼(沿用存著的權杖):不探測也不問")
    func noPairingCodeDoesNotProbe() async {
        let http = PresentingHTTP(.untrusted(Self.presented))
        let flow = await flow(http: http, store: MemoryHostStore())

        await flow.test(Self.draft(code: nil))

        #expect(http.probes == 0)
        #expect(flow.phase != .confirmTLSFingerprint(Self.presented))
    }

    @Test("沒有待確認的指紋時,確認什麼都不做")
    func trustWithoutPromptIsRefused() async {
        let flow = await flow(http: PresentingHTTP(.trusted), store: MemoryHostStore())

        #expect(!flow.trustPresentedTLSFingerprint(for: Self.draft()))
    }
}
