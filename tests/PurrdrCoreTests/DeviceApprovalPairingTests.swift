import Foundation
import PurrdrCore
import PurrdrHTTPS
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
        private func next(_ request: Request) -> HostServiceHTTPResponse {
            state.withLock { s in
                s.requests.append(request)
                return s.replies.count > 1 ? s.replies.removeFirst() : s.replies[0]
            }
        }
        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
            next(Request(method: "POST", url: url, token: bearerToken, body: body))
        }
        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
            next(Request(method: "GET", url: url, token: bearerToken, body: nil))
        }
    }

    static func json(_ text: String, status: Int = 200) -> HostServiceHTTPResponse {
        HostServiceHTTPResponse(status: status, body: Data(text.utf8))
    }

    let address = HostServiceAddress("studio.tail1234.ts.net")!

    @Test("配對時帶 device_approval: true;回應有待核准就帶回狀態與驗證碼")
    func pairDeclaresApprovalAndReturnsPending() async throws {
        let http = RecordingHTTP([Self.json(#"{"device_id":"d1","device_token":"tok","read_only":false,"approval":{"status":"pending","verification_code":"482913","expires_at":"2026-12-06T10:10:00Z"}}"#)])

        let device = try await HostServicePairing(http: http).pair(address: address, pairingCode: "K7QM-2XPA", deviceName: "iPhone")

        let body = try #require(http.requests.first?.body)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["device_approval"] as? Bool == true)
        #expect(device.approval == .pending(code: "482913", expiresAt: "2026-12-06T10:10:00Z"))
    }

    @Test("待核准帶 approval_id(purrdr.host#369):配對回應與狀態查詢都帶回,用來認出自己的核准請求")
    func pendingCarriesApprovalID() async throws {
        let pairBody = #"{"device_id":"9f2c41d07ab3e655","device_token":"tok","read_only":false,"approval":{"status":"pending","verification_code":"482913","expires_at":"2026-12-05T09:40:00Z","approval_id":"9f2c41d07ab3e655"}}"#
        let statusBody = #"{"status":"pending","verification_code":"482913","expires_at":"2026-12-05T09:40:00Z","approval_id":"9f2c41d07ab3e655"}"#
        let http = RecordingHTTP([Self.json(pairBody), Self.json(statusBody)])
        let pairing = HostServicePairing(http: http)

        let device = try await pairing.pair(address: address, pairingCode: "K7QM-2XPA", deviceName: "iPhone")
        let status = try await pairing.approvalStatus(address: address, deviceToken: "tok")

        let expected = DeviceApproval.pending(code: "482913", expiresAt: "2026-12-05T09:40:00Z", approvalID: "9f2c41d07ab3e655")
        #expect(device.approval == expected)
        #expect(status == expected)
        #expect(expected.approvalID == "9f2c41d07ab3e655")
        #expect(DeviceApproval.pending(code: "482913", expiresAt: nil).approvalID == nil)
    }

    @Test("回應沒有 approval(第一台裝置或舊版主機服務)就是已核准")
    func missingApprovalMeansApproved() async throws {
        let http = RecordingHTTP([Self.json(#"{"device_id":"d1","device_token":"tok","read_only":false}"#)])

        let device = try await HostServicePairing(http: http).pair(address: address, pairingCode: "K7QM-2XPA", deviceName: "iPhone")

        #expect(device.approval == .approved)
    }

    @Test("查核准狀態:GET /v1/pair/status 帶裝置權杖;四種狀態都解得出來", arguments: [
        (#"{"status":"approved"}"#, DeviceApproval.approved),
        (#"{"status":"denied"}"#, .denied),
        (#"{"status":"expired"}"#, .expired),
        (#"{"status":"pending","verification_code":"111222","expires_at":"2026-12-06T10:10:00Z"}"#, .pending(code: "111222", expiresAt: "2026-12-06T10:10:00Z")),
    ])
    func statusPolling(body: String, expected: DeviceApproval) async throws {
        let http = RecordingHTTP([Self.json(body)])

        let state = try await HostServicePairing(http: http).approvalStatus(address: address, deviceToken: "tok")

        #expect(state == expected)
        #expect(http.requests.first?.method == "GET")
        #expect(http.requests.first?.url.absoluteString == "https://studio.tail1234.ts.net/v1/pair/status")
        #expect(http.requests.first?.token == "tok")
    }

    @Test("查狀態被限流(429):丟出可重試的錯誤,不當成拒絕")
    func rateLimitedStatusIsNotADenial() async throws {
        let http = RecordingHTTP([Self.json(#"{"type":"error","code":"rate_limited","message":"slow down"}"#, status: 429)])

        await #expect(throws: (any Error).self) {
            _ = try await HostServicePairing(http: http).approvalStatus(address: address, deviceToken: "tok")
        }
    }
}
