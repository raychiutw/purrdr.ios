import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrHTTPS
import Testing

/// 分段連線診斷(#898):連線方式 × 錯誤 → 每段狀態、headline、步驟。
@Suite("分段連線診斷")
struct ConnectionDiagnosisTests {
    typealias Kind = ConnectionDiagnosis.Segment.Kind
    typealias Status = ConnectionDiagnosis.Segment.Status

    private struct Row: Sendable {
        var name: String
        var method: HostConfiguration.ConnectionMethod
        var error: any Error
        var failed: Kind
    }

    private static let rows: [Row] = [
        Row(name: "Tailscale SSH 找不到主機", method: .tailscaleSSH, error: SSHConnectionError.hostNotFound, failed: .network),
        Row(name: "Tailscale SSH 逾時", method: .tailscaleSSH, error: SSHConnectionError.timedOut, failed: .network),
        Row(name: "Tailscale SSH 被拒絕", method: .tailscaleSSH, error: SSHConnectionError.connectionRefused, failed: .sshd),
        Row(name: "OpenSSH 認證失敗", method: .openSSH, error: SSHConnectionError.authenticationFailed, failed: .sshd),
        Row(name: "SSH 主機服務沒裝", method: .openSSH, error: HostServiceBridgeError.notInstalled, failed: .hostService),
        Row(name: "SSH 主機服務太舊", method: .tailscaleSSH, error: HostServiceBridgeError.updateRequired, failed: .hostService),
        Row(name: "SSH 橋接其他失敗", method: .tailscaleSSH, error: HostServiceBridgeError.failed(exitCode: 9, message: "x"), failed: .hostService),
        Row(name: "SSH herdr 沒在跑", method: .tailscaleSSH, error: HostProbeError.serverNotRunning, failed: .herdr),
        Row(name: "HTTPS Tailscale 沒開", method: .https, error: HostServiceError.notOnTailnet, failed: .network),
        Row(name: "HTTPS 位址沒回應", method: .https, error: HostServiceError.unreachable, failed: .serve),
        Row(name: "HTTPS 不是 Purrdr", method: .https, error: HostServiceError.notHostService, failed: .serve),
        Row(name: "HTTPS 主機服務沒在執行", method: .https, error: HostServiceError.hostServiceNotRunning, failed: .hostService),
        Row(name: "HTTPS 權杖失效", method: .https, error: HostServiceError.deviceTokenInvalid, failed: .hostService),
        Row(name: "HTTPS herdr 不可用", method: .https, error: HostServiceError.herdrUnavailable, failed: .herdr),
    ]

    @Test("每個情境:失敗那段標失敗、前面標正常、後面未知", arguments: rows.map(\.name))
    func segmentsAroundTheFailure(name: String) throws {
        let row = try #require(Self.rows.first { $0.name == name })
        let diagnosis = ConnectionDiagnosis(method: row.method, error: row.error)
        let kinds = diagnosis.segments.map(\.kind)
        let index = try #require(kinds.firstIndex(of: row.failed))
        for (position, segment) in diagnosis.segments.enumerated() {
            let expected: Status = position < index ? .ok : position == index ? .failed : .unknown
            #expect(segment.status == expected, "\(segment.kind)")
        }
        #expect(diagnosis.failedSegment?.kind == row.failed)
        #expect(!diagnosis.headline.isEmpty)
        #expect(!diagnosis.steps.isEmpty)
    }

    @Test("SSH 的段落:手機、網路、sshd、主機服務、herdr;HTTPS 用 Serve 取代 sshd")
    func segmentLists() {
        #expect(ConnectionDiagnosis(method: .tailscaleSSH, error: SSHConnectionError.timedOut).segments.map(\.kind)
            == [.phone, .network, .sshd, .hostService, .herdr])
        #expect(ConnectionDiagnosis(method: .https, error: HostServiceError.unreachable).segments.map(\.kind)
            == [.phone, .network, .serve, .hostService, .herdr])
    }

    @Test("主機橋接結束碼 3:主機服務沒在執行")
    func exitCodeThree() {
        let error = BridgedWebSocket.exitError(3, stderr: "")
        let diagnosis = ConnectionDiagnosis(method: .tailscaleSSH, error: error)
        #expect(diagnosis.failedSegment?.kind == .hostService)
        #expect(diagnosis.headline == String(localized: "The Purrdr host service isn’t running"))
        #expect(diagnosis.steps.contains { $0.command != nil })
    }

    @Test("不認得的錯誤:全部未知,仍有 headline 與步驟")
    func unknownError() {
        struct Odd: Error {}
        let diagnosis = ConnectionDiagnosis(method: .https, error: Odd())
        #expect(diagnosis.failedSegment == nil)
        #expect(diagnosis.segments.allSatisfy { $0.status == .unknown })
        #expect(!diagnosis.headline.isEmpty)
    }

    @Test("原始原因收進進階資訊,不進 headline 與步驟")
    func rawReason() {
        let error = HostServiceBridgeError.failed(exitCode: 9, message: "boom: secret-path")
        let diagnosis = ConnectionDiagnosis(method: .openSSH, error: error)
        #expect(diagnosis.rawReason?.contains("boom: secret-path") == true)
        #expect(!diagnosis.headline.contains("boom"))
        #expect(!diagnosis.steps.contains { $0.text.contains("boom") })
    }

    @Test("沒有連線方式時用兩種都適用的說法")
    func noMethod() {
        let diagnosis = ConnectionDiagnosis(method: nil, error: SSHConnectionError.timedOut)
        #expect(diagnosis.failedSegment?.kind == .network)
    }
}
