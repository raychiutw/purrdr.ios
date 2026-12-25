import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 新裝置核准(#904、purrdr.host#205):配對時宣告認得待核准流程、讀回核准狀態與驗證碼、輪詢結果。
@Suite("新裝置核准:配對與輪詢")
struct DeviceApprovalPairingTests {
    /// 記錄請求、依序回應的 HTTP 替身。
    final class RecordingHTTP: HostServiceHTTPSending {
        struct Request: Sendable { var method: String; var url: URL; var token: String?; var body: Data? }
        private let state: Mutex<(replies: [HostServiceHTTPResponse], requests: [Request])>
        init(_ replies: [HostServiceHTTPResponse]) { state = Mutex((replies, [])) }
        var requests: [Request] { state.withLock { $0.requests } }
        private func next(_ request: Request) throws -> HostServiceHTTPResponse {
            try state.withLock { s in
                s.requests.append(request)
                return try s.replies.count > 1 ? s.replies.removeFirst() : s.replies.element(at: 0)
            }
        }
        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
            try next(Request(method: "POST", url: url, token: bearerToken, body: body))
        }
        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
            try next(Request(method: "GET", url: url, token: bearerToken, body: nil))
        }
    }

    static func json(_ text: String, status: Int = 200) -> HostServiceHTTPResponse {
        HostServiceHTTPResponse(status: status, body: Data(text.utf8))
    }

    let address = HostServiceAddress("studio.tail1234.ts.net")!

    static func paired(approval: String) -> HostServiceHTTPResponse {
        json(#"{"device_id":"9f2c41d07ab3e655","device_token":"tok","read_only":false,"approval":\#(approval)}"#)
    }

    static let accepted = json(#"{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z"}"#)

    @Test("配對時帶 device_approval 與承諾;回應待核准就揭露亂數,帶回 approval_id 與自己算的驗證碼")
    func pairDeclaresApprovalAndReturnsPending() async throws {
        let http = RecordingHTTP([
            Self.paired(approval: #"{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z","approval_id":"9f2c41d07ab3e655","host_nonce":"\#(PairingHostSide.hostNonce.hex)"}"#),
            Self.accepted,
        ])

        let device = try await HostServicePairing.untimed(http: http).pair(address: address, pairingCode: "K7QM-2XPA", deviceName: "iPhone")

        #expect(http.requests.map(\.url.path) == ["/v1/pair", "/v1/pair/reveal"])
        #expect(http.requests.map(\.token) == [nil, "tok"])
        let body = try #require(try http.requests.element(at: 0).body)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["device_approval"] as? Bool == true)
        let host = PairingHostSide()
        try host.begin(url: http.requests.element(at: 0).url, body: http.requests.element(at: 0).body)
        #expect(try host.reveal(body: http.requests.element(at: 1).body))
        #expect(device.approval == .pending(code: host.verificationCode, expiresAt: "2026-12-06T10:10:00Z", approvalID: "9f2c41d07ab3e655"))
    }

    @Test("查核准狀態:GET /v1/pair/status 帶裝置權杖;四種狀態都解得出來,主機給的驗證碼不帶回", arguments: [
        (#"{"status":"approved"}"#, DeviceApproval.approved),
        (#"{"status":"denied"}"#, .denied),
        (#"{"status":"expired"}"#, .expired),
        (#"{"status":"pending","verification_code":"111222","expires_at":"2026-12-06T10:10:00Z"}"#, .pending(code: nil, expiresAt: "2026-12-06T10:10:00Z")),
    ])
    func statusPolling(body: String, expected: DeviceApproval) async throws {
        let http = RecordingHTTP([Self.json(body)])

        let state = try await HostServicePairing.untimed(http: http).approvalStatus(address: address, deviceToken: "tok")

        #expect(state == expected)
        #expect(http.requests.first?.method == "GET")
        #expect(http.requests.first?.url.absoluteString == "https://studio.tail1234.ts.net/v1/pair/status")
        #expect(http.requests.first?.token == "tok")
    }

    @Test("查狀態被限流(429):丟出可重試的錯誤,不當成拒絕")
    func rateLimitedStatusIsNotADenial() async throws {
        let http = RecordingHTTP([Self.json(#"{"type":"error","code":"rate_limited","message":"slow down"}"#, status: 429)])

        await #expect(throws: (any Error).self) {
            _ = try await HostServicePairing.untimed(http: http).approvalStatus(address: address, deviceToken: "tok")
        }
    }
}
