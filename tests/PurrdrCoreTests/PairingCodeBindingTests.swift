import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 驗證碼只來自這支裝置的計算、綁定實際的連線,回應不合規則就停止:HTTPS 配對。
@Suite("配對驗證碼綁定連線:HTTPS")
struct PairingCodeBindingTests {
    typealias RecordingHTTP = DeviceApprovalPairingTests.RecordingHTTP

    static let address = HostServiceAddress("studio.example.ts.net")!
    static let nonce = PairingHostSide.hostNonce.hex
    static let accepted = PairingHostSide.json(PairingHostSide.pending())

    static func pair(_ http: some HostServiceHTTPSending, address: HostServiceAddress = address) async throws -> PairedDevice {
        try await HostServicePairing.untimed(http: http).pair(address: address, pairingCode: "K7QM-2XPA", deviceName: "iPhone")
    }

    static func shownCode(_ device: PairedDevice) -> String? {
        if case .pending(let code, _, _) = device.approval { code } else { nil }
    }

    @Test("主機在配對回應與揭露回應都另外給驗證碼:顯示的是自己算的那一個")
    func hostSuppliedCodeIsIgnored() async throws {
        let http = RecordingHTTP([DeviceApprovalPairingTests.paired(
            approval: #"{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z","host_nonce":"\#(Self.nonce)"}"#), Self.accepted])

        let code = try #require(Self.shownCode(try await Self.pair(http)))

        #expect(code != "482913")
        #expect(code.count == 6)
        let host = PairingHostSide()
        try host.begin(url: http.requests.element(at: 0).url, body: http.requests.element(at: 0).body)
        try #require(http.requests.count == 2)
        #expect(try host.reveal(body: http.requests.element(at: 1).body))
        #expect(code == host.verificationCode)
    }

    @Test("沒有合法的主機亂數、直接說已核准、沒有核准資訊:停止、不揭露、不重送,請使用者更新主機服務", arguments: [
        #"{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z"}"#,
        #"{"status":"pending","verification_code":"482913","host_nonce":"C0C1C2C3C4C5C6C7C8C9CACBCCCDCECFD0D1D2D3D4D5D6D7D8D9DADBDCDDDEDF"}"#,
        #"{"status":"pending","verification_code":"482913","host_nonce":"c0c1"}"#,
        #"{"status":"approved"}"#,
        #"{"status":"approved","host_nonce":"\#(PairingHostSide.hostNonce.hex)"}"#,
        #"{"status":"denied"}"#,
        "null",
    ])
    func incompleteApprovalStops(approval: String) async {
        let http = RecordingHTTP([DeviceApprovalPairingTests.paired(approval: approval), Self.accepted])

        await #expect(throws: HostPairingError.hostServiceOutdated) { _ = try await Self.pair(http) }

        #expect(http.requests.map(\.url.path) == ["/v1/pair"])
    }

    @Test("揭露時主機說已核准、回看不懂的狀態、拒絕亂數或轉址:停止,沒有驗證碼也沒有權杖", arguments: [
        (200, #"{"status":"approved"}"#), (200, #"{"status":"later"}"#), (200, "{}"), (204, ""),
        (307, ""), (400, #"{"type":"error","code":"invalid_message","message":"x"}"#),
        (401, #"{"type":"error","code":"device_token_invalid","message":"x"}"#), (404, ""),
    ])
    func unexpectedRevealAnswerStops(status: Int, body: String) async {
        let http = RecordingHTTP([
            DeviceApprovalPairingTests.paired(approval: #"{"status":"pending","host_nonce":"\#(Self.nonce)"}"#),
            DeviceApprovalPairingTests.json(body, status: status),
        ])

        await #expect(throws: HostPairingError.stopped) { _ = try await Self.pair(http) }

        #expect(http.requests.map(\.url.path) == ["/v1/pair", "/v1/pair/reveal"])
    }

    @Test("配對請求被轉址:不跟過去,轉址的目標收不到配對碼")
    func redirectIsNotFollowed() async throws {
        let target = try await FakeHostService.start()
        defer { Task { await target.stop() } }
        var settings = FakeHostService.Settings()
        settings.pairRedirectLocation = "http://127.0.0.1:\(target.port)/v1/pair"
        let service = try await FakeHostService.start(settings)
        defer { Task { await service.stop() } }

        await #expect(throws: (any Error).self) { _ = try await Self.pair(service.pairingHTTP) }

        #expect(target.log.pairRequests.isEmpty)
    }

    @Test("兩端的 TLS 公鑰或位址不同:綁定值不同,揭露的亂數對不上承諾,主機不收", arguments: [
        ("https://studio.example.ts.net", "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY"), ("https://other.example.ts.net", nil),
    ] as [(String, String?)])
    func differentKeyOrAddressDoesNotMatchTheHost(hostAddress: String, hostPin: String?) async {
        let host = PairingHostSide(publicAddress: hostAddress, tlsPin: hostPin.flatMap(TLSKeyFingerprint.init(base64URL:)))
        let http = HostServicePairingTests.StubHTTP { url, body in
            host.respond(to: url, body: body, deviceToken: "tok") ?? DeviceApprovalPairingTests.json("", status: 404)
        }

        await #expect(throws: HostPairingError.stopped) { _ = try await Self.pair(http) }

        #expect(host.reveals == 1)
        #expect(host.verificationCode == nil)
    }

    @Test("算不出標準形式的位址(不是 https):不送出配對碼")
    func unbindableAddressSendsNothing() async throws {
        let http = RecordingHTTP([Self.accepted])
        let local = try #require(HostServiceAddress("http://127.0.0.1:47820"))

        await #expect(throws: HostPairingError.addressNotSupported) {
            _ = try await Self.pair(http, address: local)
        }

        #expect(http.requests.isEmpty)
    }
}

/// 同一套規則經純中繼配對。
@Suite("配對驗證碼綁定連線:中繼")
struct RelayPairingCodeBindingTests {
    private static let otherNonce = PairingNonce(bytes: Data(repeating: 0x11, count: 32))!

    private func collect(_ relay: FakePairingRelay) async throws -> (statuses: [RelayPairingStatus], failure: (any Error)?) {
        let fingerprint = RelayPairingInvitation.fingerprint(ofHostPublicKey: relay.hostPublicKey)
        let url = try #require(URL(string: "purrdr://pair?address=&code=K7QM-2XPA&relay_key_hash=\(String(repeating: "ab", count: 32))"
            + "&host_fingerprint=\(fingerprint)&relay_url=https%3A%2F%2Frelay.example.test&pairing_app_key=\(String(repeating: "ef", count: 32))"))
        let invitation = try #require(RelayPairingInvitation(link: url))
        var statuses: [RelayPairingStatus] = []
        do {
            for try await status in RelayPairingClient(connecting: relay).pair(invitation: invitation, deviceName: "iPhone") { statuses.append(status) }
        } catch {
            return (statuses, error)
        }
        return (statuses, nil)
    }

    @Test("主機另外給驗證碼:顯示的是自己算的那一個")
    func hostSuppliedCodeIsIgnored() async throws {
        let relay = FakePairingRelay(script: .steps([
            .status(FakePairingRelay.pending(code: "482913")), .awaitReveal, .status(FakePairingRelay.approved(deviceToken: "tok")),
        ]))

        let result = try await collect(relay)

        let code = try #require(relay.log.verificationCode)
        #expect(result.statuses == [
            .pending(verificationCode: code, expiresAt: "2026-12-07T10:10:00Z"), .approved(deviceToken: "tok"),
        ])
        #expect(result.failure == nil)
    }

    @Test("待核准沒有主機亂數、或還沒揭露就直接核准:停止,不揭露、不交出權杖", arguments: [
        FakePairingRelay.pending(hostNonce: nil, code: "482913"), FakePairingRelay.approved(deviceToken: "tok"),
    ])
    func missingNonceOrEarlyApprovalStops(first: String) async throws {
        let relay = FakePairingRelay(script: .steps([.status(first), .status(FakePairingRelay.approved(deviceToken: "tok"))]))

        let result = try await collect(relay)

        #expect(result.statuses.isEmpty)
        #expect(result.failure as? RelayPairingError == .hostServiceOutdated)
        #expect(relay.log.plaintexts.count == 1)
        #expect(relay.log.closedByApp == 1)
    }

    @Test("待核准只收一次,之後再收到就停止,驗證碼不變")
    func secondPendingStops() async throws {
        let relay = FakePairingRelay(script: .steps([
            .status(FakePairingRelay.pending(code: "482913")), .awaitReveal,
            .status(FakePairingRelay.pending(hostNonce: Self.otherNonce, code: "771200")), .status(FakePairingRelay.approved(deviceToken: "tok")),
        ]))

        let result = try await collect(relay)

        let code = try #require(relay.log.verificationCode)
        #expect(result.statuses == [.pending(verificationCode: code, expiresAt: "2026-12-07T10:10:00Z")])
        #expect(result.failure as? RelayPairingError == .unexpectedMessage)
    }
}
