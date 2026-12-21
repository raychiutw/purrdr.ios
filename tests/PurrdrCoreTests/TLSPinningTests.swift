import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import Synchronization
import Testing
#if canImport(Security)
import Security
#endif

/// 主機服務對外 TLS 監聽的指紋釘選(purrdr.ios#1568、purrdr.host#420、ADR-0036)。
/// 測試憑證是 openssl 產生的兩張自簽 P-256 憑證;期望的指紋由 openssl 對憑證的 SPKI 另外算出,不是用被測程式算的。
@Suite("TLS 指紋釘選")
struct TLSPinningTests {
    static let certificateA = Data(
        base64Encoded: "MIIBmTCCAT6gAwIBAgIUUSs4cVtpA92fTmzXFmAc5YcS7VswCgYIKoZIzj0EAwIwGTEXMBUGA1UEAwwOaG9zdC1hLmV4YW1wbGUwHhcNMjYxMjIxMTMwMDIwWhcNMzYxMjE4MTMwMDIwWjAZMRcwFQYDVQQDDA5ob3N0LWEuZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABIlWwl0r0cWhaKlidJavyGCX65z+oUO+8IBorI5yNyd1SWtduggq8OG9bJpv89gR8nL6zljkuXwk2FtXcyIAgbyjZDBiMB0GA1UdDgQWBBTmKk7q4fE7QL9btNj1hzWfvDNqaTAfBgNVHSMEGDAWgBTmKk7q4fE7QL9btNj1hzWfvDNqaTAPBgNVHRMBAf8EBTADAQH/MA8GA1UdEQQIMAaHBMsAcQUwCgYIKoZIzj0EAwIDSQAwRgIhAP4/bLju+AKOhPxtYfkSz6lYT/u5jqIsehJ2MDM2E1o6AiEA8pLU14a0FjLfGDQSrBvzOSzQ472CA0n/Xthu3fgbmKY=")!
    static let certificateB = Data(
        base64Encoded: "MIIBmDCCAT6gAwIBAgIUBDGyM3lmaHIeI6KIoeK46fV1ed4wCgYIKoZIzj0EAwIwGTEXMBUGA1UEAwwOaG9zdC1iLmV4YW1wbGUwHhcNMjYxMjIxMTMwMDIwWhcNMzYxMjE4MTMwMDIwWjAZMRcwFQYDVQQDDA5ob3N0LWIuZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABOqlYvN1E8ehpLtkaB+F7nnX8q3X/YzO6Te14oE3mVv5zPUWhXkSFyr3bjOgkEdFOzmWEEfgXZ8rkdiOJIFczg+jZDBiMB0GA1UdDgQWBBRRF3osf/CYInGxkAG42HdAkmfQPjAfBgNVHSMEGDAWgBRRF3osf/CYInGxkAG42HdAkmfQPjAPBgNVHRMBAf8EBTADAQH/MA8GA1UdEQQIMAaHBMsAcQUwCgYIKoZIzj0EAwIDSAAwRQIhAKfTdOTdJkSMdNuIHJM0Hg4oLr/tLa5H1W7hJkWZBE9jAiAwBa1OSBFUi4/NiwVhRG9M0dpDkO4LGIf5/gcgQ8SbGg==")!
    /// openssl 算出的各憑證 SPKI 的 SHA-256。
    static let pinA = TLSKeyFingerprint(base64URL: "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")!
    static let pinB = TLSKeyFingerprint(base64URL: "iBz-Wc0hhd1vKEeNbaGrTW-8j8HS2iMWAN5wAXFshvU")!

    // MARK: - 指紋格式

    @Test("指紋:43 字元 base64url 解成 32 位元組,hex 與 base64url 都能還原")
    func fingerprintFormats() throws {
        let pin = Self.pinA

        #expect(pin.hex == "4c2d253b755e278fd9fc94d2dac246cc95b60237842dd7675c89cb21b79d6936")
        #expect(pin.base64URL == "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")
    }

    @Test(
        "指紋:長度、字元集或非正規編碼(尾端位元非零)都拒絕",
        arguments: [
            "", "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaT", "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTYY",
            "TC0lO3VeJ4/Z/JTS2sJGzJW2AjeELddnXInLIbedaTY", "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTZ",
            "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaT=",
        ])
    func fingerprintRejectsMalformedText(text: String) {
        #expect(TLSKeyFingerprint(base64URL: text) == nil)
    }

    // MARK: - 位址與主機設定

    @Test("位址的指紋:預設沒有;帶指紋的位址與沒有指紋的不相等")
    func addressCarriesPin() throws {
        let plain = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        var pinned = plain
        pinned.tlsPin = Self.pinA

        #expect(plain.tlsPin == nil)
        #expect(pinned.tlsPin == Self.pinA)
        #expect(pinned != plain)
    }

    @Test("連結的 tf 不合規:整個連結視為格式錯誤,不退回系統 CA(不降級)")
    func malformedTLSPinFailsClosed() throws {
        let url = try #require(URL(string: "purrdr://pair?address=https%3A%2F%2F203.0.113.5%3A47821&code=K7QM-2XPA&tf=short"))

        #expect(throws: HostServicePairingLinkError.malformed) { try HostServicePairingLink(url: url) }
    }

    @Test("指紋存在那一組連線方式上:存檔再讀回,其他連線方式不受影響")
    func pinIsStoredOnThatConnectionMethodOnly() throws {
        var pinned = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        pinned.tlsPin = Self.pinA
        let tailscale = try #require(HostServiceAddress("https://studio.tail1234.ts.net"))
        let ssh = HostConfiguration.SSHSettings(endpoint: SSHEndpoint(host: "box", username: "ops"))
        let host = HostConfiguration(
            name: "Studio", connection: .https(pinned),
            alternateConnections: [.https(tailscale), .tailscaleSSH(ssh)])

        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))

        #expect(decoded == host)
        #expect(decoded.connection.hostService?.tlsPin == Self.pinA)
        #expect(decoded.alternateConnections.compactMap(\.hostService).allSatisfy { $0.tlsPin == nil })
    }

    @Test("沒有指紋的舊資料讀回來沒有指紋")
    func legacyDataHasNoPin() throws {
        let address = try #require(HostServiceAddress("https://studio.tail1234.ts.net"))
        let host = HostConfiguration(name: "Studio", hostService: address)

        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))

        #expect(decoded.hostService?.tlsPin == nil)
    }

    // MARK: - 信任判斷

    @Test("憑證的 SPKI 指紋:與 openssl 算的一致")
    func fingerprintOfCertificate() {
        #expect(TLSPinPolicy.fingerprint(ofCertificate: Self.certificateA) == Self.pinA)
        #expect(TLSPinPolicy.fingerprint(ofCertificate: Self.certificateB) == Self.pinB)
    }

    @Test("不是憑證的位元組:取不到指紋")
    func garbageHasNoFingerprint() {
        #expect(TLSPinPolicy.fingerprint(ofCertificate: Data([0x30, 0x03, 0x02, 0x01, 0x00])) == nil)
        #expect(TLSPinPolicy.fingerprint(ofCertificate: Data()) == nil)
    }

    @Test("有指紋且相符:接受(自簽憑證不經系統 CA)")
    func matchingPinAccepts() {
        #expect(TLSPinPolicy.decision(pin: Self.pinA, leafCertificateDER: Self.certificateA) == .accept)
    }

    @Test("有指紋但不符:擋下")
    func mismatchingPinRejects() {
        #expect(TLSPinPolicy.decision(pin: Self.pinA, leafCertificateDER: Self.certificateB) == .reject)
    }

    @Test("有指紋但讀不到憑證:擋下(不降級)")
    func pinWithoutCertificateRejects() {
        #expect(TLSPinPolicy.decision(pin: Self.pinA, leafCertificateDER: nil) == .reject)
    }

    @Test("沒有指紋:走系統 CA,不論憑證是什麼")
    func noPinUsesSystemTrust() {
        #expect(TLSPinPolicy.decision(pin: nil, leafCertificateDER: Self.certificateA) == .useSystemTrust)
        #expect(TLSPinPolicy.decision(pin: nil, leafCertificateDER: nil) == .useSystemTrust)
    }

    #if canImport(Security)
    @Test("真的 SecTrust:相符通過、不符擋下、無指紋交給系統(自簽憑證系統不信任)")
    func decisionFromServerTrust() throws {
        let certificate = try #require(SecCertificateCreateWithData(nil, Self.certificateA as CFData))
        var trust: SecTrust?
        #expect(SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &trust) == errSecSuccess)
        let serverTrust = try #require(trust)

        #expect(TLSPinPolicy.decision(pin: Self.pinA, trust: serverTrust) == .accept)
        #expect(TLSPinPolicy.decision(pin: Self.pinB, trust: serverTrust) == .reject)
        #expect(TLSPinPolicy.decision(pin: nil, trust: serverTrust) == .useSystemTrust)
        #expect(!SecTrustEvaluateWithError(serverTrust, nil))
    }
    #endif

    // MARK: - 傳輸

    @Test("HTTPS 傳輸連線時帶上這組位址的指紋")
    func webSocketTransportPassesPin() async throws {
        var address = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        address.tlsPin = Self.pinA
        let connector = PinRecordingConnector()

        _ = try? await WebSocketHostServiceTransport(address: address, connecting: connector).open(bearerToken: "token")

        #expect(connector.pins == [Self.pinA])
    }

    @Test("沒有指紋的位址:傳輸不帶指紋(系統 CA)")
    func webSocketTransportWithoutPin() async throws {
        let address = try #require(HostServiceAddress("https://studio.tail1234.ts.net"))
        let connector = PinRecordingConnector()

        _ = try? await WebSocketHostServiceTransport(address: address, connecting: connector).open(bearerToken: "token")

        #expect(connector.pins == [nil])
    }

    @Test("配對與撤銷的 HTTPS 請求也帶這組位址的指紋")
    func pairingPassesPin() async throws {
        var address = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        address.tlsPin = Self.pinA
        let http = PinRecordingHTTP()
        let pairing = HostServicePairing(http: http)

        _ = try? await pairing.pair(address: address, pairingCode: "K7QM-2XPA", deviceName: "Ray 的 iPhone")
        _ = try? await pairing.approvalStatus(address: address, deviceToken: "token")
        try? await pairing.revoke(address: address, deviceToken: "token")

        #expect(http.pins == [Self.pinA, Self.pinA, Self.pinA])
    }

    @Test("握手時指紋不符:換成「TLS 金鑰已更換」,不是含糊的連線失敗")
    func pinMismatchIsReportedAsKeyChanged() {
        let error = URLSessionHostServiceTransport.hostServiceError(
            URLError(.cancelled), status: nil, hostName: "203.0.113.5", tlsPinRejected: true)

        #expect(error == .tlsKeyChanged)
    }

    @Test("沒有指紋不符時照原本的對應")
    func withoutPinMismatchErrorsAreUnchanged() {
        let error = URLSessionHostServiceTransport.hostServiceError(
            URLError(.timedOut), status: nil, hostName: "203.0.113.5", tlsPinRejected: false)

        #expect(error == .unreachable)
    }

    @Test("指紋不符不重試、不換組:算身分不符,要使用者處理")
    func keyChangedIsIdentityMismatch() {
        #expect(DialFailure.classify(HostServiceError.tlsKeyChanged) == .identityMismatch)
    }
}

/// 記錄連線時帶的指紋;一律連線失敗。
private final class PinRecordingConnector: WebSocketConnecting {
    private let recorded = Mutex<[TLSKeyFingerprint?]>([])
    var pins: [TLSKeyFingerprint?] { recorded.withLock { $0 } }

    func connect(to url: URL, bearerToken: String) async throws -> any WebSocketSession {
        try await connect(to: url, bearerToken: bearerToken, tlsPin: nil)
    }

    func connect(to url: URL, bearerToken: String, tlsPin: TLSKeyFingerprint?) async throws -> any WebSocketSession {
        recorded.withLock { $0.append(tlsPin) }
        throw HostServiceError.unreachable
    }
}

/// 記錄 HTTPS 請求帶的指紋;一律連線失敗。
private final class PinRecordingHTTP: HostServiceHTTPSending {
    private let recorded = Mutex<[TLSKeyFingerprint?]>([])
    var pins: [TLSKeyFingerprint?] { recorded.withLock { $0 } }

    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        try await post(url, bearerToken: bearerToken, body: body, tlsPin: nil)
    }

    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        try await get(url, bearerToken: bearerToken, tlsPin: nil)
    }

    func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        recorded.withLock { $0.append(tlsPin) }
        throw HostServiceError.unreachable
    }

    func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        recorded.withLock { $0.append(tlsPin) }
        throw HostServiceError.unreachable
    }
}
