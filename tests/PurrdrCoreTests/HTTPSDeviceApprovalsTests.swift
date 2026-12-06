import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 已核准裝置這一側(#904、purrdr.host#205):訂閱新裝置核准、核准或拒絕。
@Suite("HTTPS 新裝置核准(核准端)", .timeLimit(.minutes(1)))
struct HTTPSDeviceApprovalsTests {
    static let pendingJSON = #"{"approval_id":"ap1","device_name":"Ray 的 iPad","read_only":false,"requested_at":"2026-12-06T10:00:00Z","expires_at":"2026-12-06T10:10:00Z"}"#

    private static func start(
        features: [String]? = ["device_approval"], readOnly: Bool = false, answerError: String? = nil
    ) -> (connection: HTTPSHostConnection, socket: ApprovalSocket) {
        let socket = ApprovalSocket(features: features, readOnly: readOnly, answerError: answerError)
        return (HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" }), socket)
    }

    @Test("訂閱:第一項是目前在等的請求,之後是推送的開啟與結束;請求不帶驗證碼")
    func subscribeYieldsSnapshotThenPushes() async throws {
        let (connection, socket) = Self.start()
        var updates = try await connection.subscribeToDeviceApprovals().makeAsyncIterator()

        let first = try #require(try await updates.next())
        #expect(first == .snapshot([
            DeviceApprovalRequest(id: "ap1", deviceName: "Ray 的 iPad", isReadOnly: false,
                                  requestedAt: "2026-12-06T10:00:00Z", expiresAt: "2026-12-06T10:10:00Z"),
        ]))

        await socket.push(#"{"type":"device_approval.opened","approval":{"approval_id":"ap2","device_name":"X","read_only":true,"requested_at":"a","expires_at":"b"}}"#)
        let opened = try #require(try await updates.next())
        #expect(opened == .opened(DeviceApprovalRequest(id: "ap2", deviceName: "X", isReadOnly: true, requestedAt: "a", expiresAt: "b")))

        await socket.push(#"{"type":"device_approval.closed","approval_id":"ap2","outcome":"denied"}"#)
        #expect(try #require(try await updates.next()) == .closed(id: "ap2", outcome: .denied))
    }

    @Test("核准:送 device_approval.answer,帶 approve 與使用者輸入的驗證碼")
    func approveSendsCode() async throws {
        let (connection, socket) = Self.start()

        let outcome = try await connection.answerDeviceApproval(id: "ap1", approve: true, verificationCode: "482913")

        #expect(outcome == .approved)
        let sent = try #require(socket.messages(ofType: "device_approval.answer").first)
        #expect(sent["approval_id"] as? String == "ap1")
        #expect(sent["approve"] as? Bool == true)
        #expect(sent["verification_code"] as? String == "482913")
    }

    @Test("拒絕:approve 為 false、不帶驗證碼")
    func denyOmitsCode() async throws {
        let (connection, socket) = Self.start()

        let outcome = try await connection.answerDeviceApproval(id: "ap1", approve: false, verificationCode: nil)

        #expect(outcome == .denied)
        let sent = try #require(socket.messages(ofType: "device_approval.answer").first)
        #expect(sent["approve"] as? Bool == false)
        #expect(sent["verification_code"] == nil)
    }

    @Test("驗證碼不符:codeMismatch;請求已結束:closed;唯讀裝置:readOnlyDevice", arguments: [
        ("device_approval_code_mismatch", DeviceApprovalError.codeMismatch),
        ("device_approval_closed", .closed),
    ])
    func answerErrors(code: String, expected: DeviceApprovalError) async throws {
        let (connection, _) = Self.start(answerError: code)

        await #expect(throws: expected) {
            _ = try await connection.answerDeviceApproval(id: "ap1", approve: true, verificationCode: "000000")
        }
    }

    @Test("唯讀裝置回 read_only_device")
    func readOnlyDeviceCannotAnswer() async throws {
        let (connection, _) = Self.start(answerError: "read_only_device")

        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await connection.answerDeviceApproval(id: "ap1", approve: false, verificationCode: nil)
        }
    }

    @Test("主機服務沒有 device_approval 能力:要求更新主機服務,不送訂閱")
    func withoutFeatureRequiresUpdate() async throws {
        let (connection, socket) = Self.start(features: [])

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.deviceApproval, installedVersion: "0.19.0")) {
            _ = try await connection.subscribeToDeviceApprovals()
        }
        #expect(socket.messages(ofType: "device_approvals.subscribe").isEmpty)
    }
}

private final class ApprovalSocket: HostServiceTransport, WebSocketSession {
    private let features: [String]?
    private let readOnly: Bool
    private let answerError: String?
    private let recorded = Mutex<[String]>([])
    private let streamID = Mutex<String?>(nil)
    private let mailbox = ApprovalMailbox()

    init(features: [String]?, readOnly: Bool, answerError: String?) {
        self.features = features
        self.readOnly = readOnly
        self.answerError = answerError
    }

    func messages(ofType type: String) -> [[String: Any]] {
        recorded.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { $0["type"] as? String == type }
    }

    func push(_ json: String) async {
        guard var object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return }
        object["stream_id"] = streamID.withLock { $0 }
        if let data = try? JSONSerialization.data(withJSONObject: object) { await mailbox.put(String(decoding: data, as: UTF8.self)) }
    }

    func open(bearerToken: String) async throws -> any WebSocketSession { self }

    func send(_ text: String) async throws {
        recorded.withLock { $0.append(text) }
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        guard let type = message["type"] as? String, let requestID = message["request_id"] as? String else { return }
        var reply: [String: Any]
        switch type {
        case "hello":
            reply = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.19.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": readOnly,
            ]
            if let features { reply["features"] = features }
        case "device_approvals.subscribe":
            let stream = message["stream_id"] as? String ?? ""
            streamID.withLock { $0 = stream }
            let list = try JSONSerialization.jsonObject(with: Data("[\(HTTPSDeviceApprovalsTests.pendingJSON)]".utf8))
            reply = ["type": "device_approvals.subscribe.result", "stream_id": stream, "pending": list]
        case "device_approval.answer":
            if let answerError {
                reply = ["type": "error", "code": answerError, "message": "x"]
            } else {
                reply = [
                    "type": "device_approval.answer.result", "approval_id": message["approval_id"] as? String ?? "",
                    "outcome": (message["approve"] as? Bool) == true ? "approved" : "denied",
                ]
            }
        default:
            return
        }
        reply["request_id"] = requestID
        await mailbox.put(String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self))
    }

    func receive() async throws -> WebSocketMessage { .text(await mailbox.take()) }
    func sendPing() async throws {}
    func close() async {}
}

private actor ApprovalMailbox {
    private var queued: [String] = []
    private var waiting: [CheckedContinuation<String, Never>] = []

    func put(_ text: String) {
        if waiting.isEmpty { queued.append(text) } else { waiting.removeFirst().resume(returning: text) }
    }

    func take() async -> String {
        if !queued.isEmpty { return queued.removeFirst() }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
