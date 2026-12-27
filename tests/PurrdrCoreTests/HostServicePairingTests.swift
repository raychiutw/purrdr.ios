import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 連線配對(ADR-0010):QR code 的連結、主機服務位址，以及以配對碼換裝置權杖、撤銷自己的權杖。
@Suite("連線配對")
struct HostServicePairingTests {
    @Test(
        "主機服務位址：沒寫 scheme 補 https,去掉結尾斜線;只有本機位址可以用 http",
        arguments: [
            ("studio.tail1234.ts.net", "https://studio.tail1234.ts.net"),
            ("https://Studio.tail1234.ts.net/", "https://studio.tail1234.ts.net"),
            ("  https://studio.tail1234.ts.net:8443  ", "https://studio.tail1234.ts.net:8443"),
            ("studio.tail1234.ts.net:8443", "https://studio.tail1234.ts.net:8443"),
            ("https://studio.tail1234.ts.net:443", "https://studio.tail1234.ts.net"),
            ("http://127.0.0.1:47820", "http://127.0.0.1:47820"),
        ])
    func addressNormalization(text: String, expected: String) throws {
        let address = try #require(HostServiceAddress(text))

        #expect(address.description == expected)
    }

    @Test(
        "不接受的主機服務位址",
        arguments: ["", "http://studio.tail1234.ts.net", "ftp://studio", "https://studio.ts.net/v1/ws", "https://user@studio.ts.net",
                    "https://studio.ts.net?x=1"])
    func rejectedAddresses(text: String) {
        #expect(HostServiceAddress(text) == nil)
    }

    @Test("配對與撤銷的 HTTP 請求回報位元組(數據用量,#353):送出的是請求本文，收到的是回應本文")
    func pairingAndRevokeReportTraffic() async throws {
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net"))
        let host = PairingHostSide()
        let answered = Recorded()
        let http = StubHTTP { url, body in
            let response = host.respond(to: url, body: body, deviceToken: "token")
            answered.add(.received, response?.body.count ?? 0)
            return response ?? HostServiceHTTPResponse(status: 404, body: Data())
        }
        let recorded = Recorded()
        let recording: TrafficRecording = { direction, bytes in recorded.add(direction, bytes) }

        let paired = try await HostServicePairing.untimed(http: http).pair(
            address: address, pairingCode: "K7QM-2XPA", deviceName: "iPhone", traffic: recording)
        try await HostServicePairing.untimed(http: StubHTTP { _, _ in HostServiceHTTPResponse(status: 204, body: Data()) }).revoke(
            address: address, deviceToken: paired.deviceToken, traffic: recording)

        #expect(recorded.sent > 0)
        #expect(answered.received > 0)
        #expect(recorded.received == answered.received)
    }

    struct StubHTTP: HostServiceHTTPSending {
        var respond: @Sendable (URL, Data?) -> HostServiceHTTPResponse
        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse { respond(url, body) }
        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
    }

    final class Recorded: @unchecked Sendable {
        private let lock = NSLock()
        private var totals = (sent: 0, received: 0)
        var sent: Int { lock.withLock { totals.sent } }
        var received: Int { lock.withLock { totals.received } }
        func add(_ direction: TrafficDirection, _ bytes: Int) {
            lock.withLock { if direction == .sent { totals.sent += bytes } else { totals.received += bytes } }
        }
    }

    @Test("WebSocket、配對、撤銷的網址")
    func endpoints() throws {
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net"))
        let local = try #require(HostServiceAddress("http://127.0.0.1:47820"))

        #expect(address.webSocketURL.absoluteString == "wss://studio.tail1234.ts.net/v1/ws")
        #expect(address.pairURL.absoluteString == "https://studio.tail1234.ts.net/v1/pair")
        #expect(address.revokeURL.absoluteString == "https://studio.tail1234.ts.net/v1/revoke")
        #expect(local.webSocketURL.absoluteString == "ws://127.0.0.1:47820/v1/ws")
        #expect(address.hostName == "studio.tail1234.ts.net")
        #expect(address.port == 443)
    }

    @Test("帶埠號的位址(#218,443 被其他 tailscale serve 服務占用時):WebSocket、配對、撤銷網址與舊格式端點都保留埠")
    func endpointsKeepHTTPSPort() throws {
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net:8443"))

        #expect(address.port == 8443)
        #expect(address.webSocketURL.absoluteString == "wss://studio.tail1234.ts.net:8443/v1/ws")
        #expect(address.pairURL.absoluteString == "https://studio.tail1234.ts.net:8443/v1/pair")
        #expect(address.revokeURL.absoluteString == "https://studio.tail1234.ts.net:8443/v1/revoke")
        #expect(address.legacyEndpoint == SSHEndpoint(host: "studio.tail1234.ts.net", port: 8443, username: ""))
        #expect(address == HostServiceAddress("https://studio.tail1234.ts.net:8443/"))
        #expect(address != HostServiceAddress("studio.tail1234.ts.net"))
    }

    @Test("主機服務 pair 指令印出的帶埠號配對連結(#218)")
    func pairingLinkWithHTTPSPort() throws {
        let url = try #require(URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net%3A8443&code=K7QM-2XPA"))

        let link = try HostServicePairingLink(url: url)

        #expect(link.address.description == "https://studio.tail1234.ts.net:8443")
        #expect(link.pairingCode == "K7QM-2XPA")
    }

    @Test("QR code 的配對連結 purrdr://pair?address=…&code=…")
    func pairingLink() throws {
        let url = try #require(URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net&code=K7QM-2XPA"))

        let link = try HostServicePairingLink(url: url)

        #expect(link.address == HostServiceAddress("https://studio.tail1234.ts.net"))
        #expect(link.pairingCode == "K7QM-2XPA")
        #expect(HostServicePairingLink.isPairingLink(url))
    }

    @Test(
        "不合法的配對連結",
        arguments: [
            ("purrdr://host?d=abc", HostServicePairingLinkError.notAPairingLink),
            ("purrdr://pair?address=https%3A%2F%2Fstudio.ts.net", .malformed),
            ("purrdr://pair?code=K7QM-2XPA", .malformed),
            ("purrdr://pair?address=http%3A%2F%2Fstudio.ts.net&code=K7QM-2XPA", .malformed),
        ])
    func malformedPairingLink(text: String, expected: HostServicePairingLinkError) throws {
        let url = try #require(URL(string: text))

        #expect(throws: expected) { try HostServicePairingLink(url: url) }
    }

    @Test("主機設定記得 HTTPS 連線方式與位址，存檔再讀回不變;SSH 主機沒有位址")
    func hostConfigurationRoundTrip() throws {
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net"))
        let host = HostConfiguration(name: "Studio Mac", hostService: address)

        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))

        #expect(decoded == host)
        #expect(decoded.connectionMethod == .https)
        #expect(decoded.hostService == address)
        #expect(decoded.ssh == nil)
        #expect(HostConfiguration(name: "Box", endpoint: SSHEndpoint(host: "box", username: "ops")).hostService == nil)
    }

    @Test("以配對碼換得待核准的裝置權杖:送承諾、揭露亂數,驗證碼與主機算出的相同")
    func pairs() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }

        let paired = try await HostServicePairing.untimed(http: service.pairingHTTP).pair(
            address: FakeHostService.publicAddress, pairingCode: "K7QM-2XPA", deviceName: "Ray 的 iPhone")

        let code = try #require(service.pairingHost.verificationCode)
        #expect(paired == PairedDevice(
            deviceID: "5f3a9c2e81d04b7a", deviceToken: "token-paired", readOnly: false,
            approval: .pending(code: code, expiresAt: "2026-12-06T10:10:00Z", approvalID: "5f3a9c2e81d04b7a")))
        #expect(service.pairingHost.reveals == 1)
        let body = try #require(service.log.pairRequests.first.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(body["pairing_code"] as? String == "K7QM-2XPA")
        #expect(body["device_name"] as? String == "Ray 的 iPhone")
        // 新版 app 一律宣告認得待核准流程(#904)。
        #expect(body["device_approval"] as? Bool == true)
    }

    @Test(
        "配對碼過期或不對：錯誤種類分開",
        arguments: [("OLD0-CODE", HostServiceError.pairingCodeExpired), ("ZZZZ-ZZZZ", .pairingCodeInvalid)])
    func pairingFailures(code: String, expected: HostServiceError) async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }

        await #expect(throws: expected) {
            _ = try await HostServicePairing.untimed(http: service.pairingHTTP).pair(
                address: FakeHostService.publicAddress, pairingCode: code, deviceName: "iPhone")
        }
    }

    @Test("撤銷自己的權杖：帶 Bearer 權杖;權杖已經失效也算完成")
    func revokes() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }

        try await HostServicePairing().revoke(address: service.address, deviceToken: "token-ok")
        try await HostServicePairing().revoke(address: service.address, deviceToken: "token-ok")

        #expect(service.log.revokeAuthorizations == ["Bearer token-ok", "Bearer token-ok"])
    }

    @Test("連不上主機服務：錯誤種類是 unreachable")
    func unreachable() async throws {
        let service = try await FakeHostService.start()
        let http = service.pairingHTTP
        await service.stop()

        await #expect(throws: HostServiceError.unreachable) {
            _ = try await HostServicePairing.untimed(http: http).pair(
                address: FakeHostService.publicAddress, pairingCode: "K7QM-2XPA", deviceName: "iPhone")
        }
    }
}
