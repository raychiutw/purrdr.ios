import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrHTTPS
import Testing

/// 分段連線診斷(#898):連線方式 × 錯誤 → 每段狀態、headline、步驟(含指令)。
@Suite("分段連線診斷")
struct ConnectionDiagnosisTests {
    typealias Kind = ConnectionDiagnosis.Segment.Kind
    typealias Status = ConnectionDiagnosis.Segment.Status

    private struct Row: Sendable {
        var name: String
        var method: HostConfiguration.ConnectionMethod?
        var host: String? = nil
        var error: any Error
        var failed: Kind
        var headline: String
        var commands: [String]
    }

    private static let cannotReach = "Can’t reach the computer"
    private static let tailscaleCommands = ["tailscale status"]

    private static let rows: [Row] = [
        Row(name: "Tailscale SSH 找不到主機", method: .tailscaleSSH, error: SSHConnectionError.hostNotFound, failed: .network, headline: cannotReach, commands: tailscaleCommands),
        Row(name: "Tailscale SSH 逾時", method: .tailscaleSSH, error: SSHConnectionError.timedOut, failed: .network, headline: cannotReach, commands: tailscaleCommands),
        Row(name: "OpenSSH 逾時不提 Tailscale", method: .openSSH, error: SSHConnectionError.timedOut, failed: .network, headline: cannotReach, commands: []),
        Row(name: "Tailscale SSH 被拒絕", method: .tailscaleSSH, error: SSHConnectionError.connectionRefused, failed: .network, headline: "The computer isn’t accepting connections", commands: []),
        Row(name: "OpenSSH 被拒絕不指向登入", method: .openSSH, error: SSHConnectionError.connectionRefused, failed: .network, headline: "The computer isn’t accepting connections", commands: []),
        Row(name: "OpenSSH 認證失敗", method: .openSSH, error: SSHConnectionError.authenticationFailed, failed: .signIn, headline: "The computer didn’t let you in", commands: []),
        Row(name: "SSH 中途斷線", method: .tailscaleSSH, error: SSHConnectionError.connectionLost, failed: .network, headline: "The connection dropped", commands: tailscaleCommands),
        Row(name: "SSH 主機服務沒裝", method: .openSSH, error: HostServiceBridgeError.notInstalled, failed: .purrdr, headline: "Purrdr isn’t installed on the computer", commands: []),
        Row(name: "SSH 主機服務太舊", method: .tailscaleSSH, error: HostServiceBridgeError.updateRequired, failed: .purrdr, headline: "Purrdr on the computer is out of date", commands: ["purrdr-host-service update"]),
        Row(name: "SSH 橋接其他失敗", method: .tailscaleSSH, error: HostServiceBridgeError.failed(exitCode: 9, message: "x"), failed: .purrdr, headline: "Purrdr on the computer isn’t answering", commands: ["purrdr status"]),
        Row(name: "SSH herdr 沒在跑", method: .tailscaleSSH, error: HostProbeError.serverNotRunning, failed: .agents, headline: "Your coding agents aren’t ready on the computer", commands: []),
        Row(name: "HTTPS Tailscale 沒開", method: .https, error: HostServiceError.notOnTailnet, failed: .network, headline: cannotReach, commands: tailscaleCommands),
        Row(name: "HTTPS 位址沒回應", method: .https, error: HostServiceError.unreachable, failed: .link, headline: "The computer didn’t answer", commands: ["purrdr status"]),
        Row(name: "HTTPS 不是 Purrdr", method: .https, error: HostServiceError.notHostService, failed: .link, headline: "The computer didn’t answer", commands: ["purrdr status"]),
        Row(name: "HTTPS 中途斷線保守歸網路,不指向位址", method: .https, error: HostServiceError.connectionLost, failed: .network, headline: "The connection dropped", commands: tailscaleCommands),
        Row(name: "HTTPS 主機服務沒在執行", method: .https, error: HostServiceError.hostServiceNotRunning, failed: .purrdr, headline: "Purrdr isn’t running on the computer", commands: ["purrdr status"]),
        Row(name: "HTTPS 權杖失效", method: .https, error: HostServiceError.deviceTokenInvalid, failed: .purrdr, headline: "Purrdr on the computer isn’t answering", commands: ["purrdr status"]),
        Row(name: "HTTPS herdr 不可用", method: .https, error: HostServiceError.herdrUnavailable, failed: .agents, headline: "Your coding agents aren’t ready on the computer", commands: []),
        Row(name: "沒有連線方式", method: nil, error: SSHConnectionError.timedOut, failed: .network, headline: cannotReach, commands: tailscaleCommands),
    ]

    @Test("每個情境:失敗那段標失敗、前面正常、後面未知;headline 與指令對得上", arguments: rows.map(\.name))
    func table(name: String) throws {
        let row = try #require(Self.rows.first { $0.name == name })
        let diagnosis = ConnectionDiagnosis(method: row.method, host: row.host, error: row.error)
        let kinds = diagnosis.segments.map(\.kind)
        let index = try #require(kinds.firstIndex(of: row.failed))
        for (position, segment) in diagnosis.segments.enumerated() {
            let expected: Status = position < index ? .ok : position == index ? .failed : .unknown
            #expect(segment.status == expected, "\(segment.kind)")
        }
        #expect(diagnosis.headline == row.headline)
        #expect(diagnosis.steps.compactMap(\.command) == row.commands)
        #expect(!diagnosis.steps.isEmpty)
    }

    @Test("手機這一段不會被判成失敗(沒有可靠的沒網路訊號)")
    func phoneNeverFails() {
        for row in Self.rows {
            let diagnosis = ConnectionDiagnosis(method: row.method, host: row.host, error: row.error)
            #expect(diagnosis.segments.first { $0.kind == .phone }?.status == .ok, "\(row.name)")
        }
    }

    @Test("SSH 的段落:手機、網路、登入、主機服務、herdr;HTTPS 用連結取代登入")
    func segmentLists() {
        #expect(ConnectionDiagnosis(method: .tailscaleSSH, error: SSHConnectionError.timedOut).segments.map(\.kind)
            == [.phone, .network, .signIn, .purrdr, .agents])
        #expect(ConnectionDiagnosis(method: .https, error: HostServiceError.unreachable).segments.map(\.kind)
            == [.phone, .network, .link, .purrdr, .agents])
    }

    @Test("主機橋接結束碼 3:Purrdr 沒在執行(SSH 與 HTTPS 路徑)")
    func exitCodeThree() {
        let error = BridgedWebSocket.exitError(3, stderr: "")
        for method in [HostConfiguration.ConnectionMethod.tailscaleSSH, .openSSH] {
            let diagnosis = ConnectionDiagnosis(method: method, error: error)
            #expect(diagnosis.failedSegment?.kind == .purrdr)
            #expect(diagnosis.headline == String(localized: "Purrdr isn’t running on the computer"))
            #expect(diagnosis.steps.compactMap(\.command) == ["purrdr status"])
        }
        // HTTPS 直連的 502 是同一個錯誤(`URLSessionHostServiceTransport` 把 502 換成它)。
        let https = ConnectionDiagnosis(method: .https, error: HostServiceError.hostServiceNotRunning)
        #expect(https.headline == String(localized: "Purrdr isn’t running on the computer"))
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

    @Test("OpenSSH 在外面連:不說同一個網路,改提路由器;在家裡仍說同一個網路")
    func openSSHOutside() {
        let sameNetwork = String(localized: "Make sure this iPhone is on the same network as the computer.")
        let router = String(localized: "Set up your router first so connections from outside can reach this host.")
        for host in ["home.example.com", "203.0.113.7"] {
            for error in [SSHConnectionError.timedOut, .unreachable, .connectionLost] {
                let texts = ConnectionDiagnosis(method: .openSSH, host: host, error: error).steps.map(\.text)
                #expect(!texts.contains(sameNetwork), "\(host) \(error)")
                #expect(texts.contains(router), "\(host) \(error)")
            }
        }
        for host in ["192.168.1.20", "10.0.0.5", "172.16.3.4", "studio.local", "studio", nil] as [String?] {
            let texts = ConnectionDiagnosis(method: .openSSH, host: host, error: SSHConnectionError.timedOut).steps.map(\.text)
            #expect(texts.contains(sameNetwork), "\(host ?? "nil")")
            #expect(!texts.contains(router), "\(host ?? "nil")")
        }
    }

    @Test("判斷在外面連:私有網段、區網名稱、Tailscale 不算")
    func isOutside() {
        let outside = ["home.example.com", "203.0.113.7", "172.32.0.1", "100.63.0.1", "100.128.0.1", "8.8.8.8"]
        let inside = ["192.168.0.2", "10.1.2.3", "172.16.0.1", "172.31.255.1", "169.254.1.1", "127.0.0.1", "100.64.0.1",
                      "100.101.102.103", "studio.local", "my-mac", "mac.tail1234.ts.net", "localhost", "",
                      "nas.internal", "build.corp", "router.lan", "mac.home",
                      "fc00::1", "fd12:3456::1", "fe80::1", "[fe80::1]", "2001:db8::1", "::ffff:8.8.8.8"]
        for host in outside { #expect(ConnectionDiagnosis.isOutside(host: host), "\(host)") }
        for host in inside { #expect(!ConnectionDiagnosis.isOutside(host: host), "\(host)") }
    }

    @Test("畫面文字不出現技術詞(SSH、herdr、Port、protocol、address、Host Service)")
    func plainLanguage() {
        let banned = ["SSH", "herdr", "Port", "protocol", "address", "sshd", "daemon", "Host Service"]
        // 例外:按鈕名稱「Install or Update the Host Service」要照畫面上的字說,否則使用者找不到。
        let buttonName = "Install or Update the Host Service"
        for row in Self.rows {
            let diagnosis = ConnectionDiagnosis(method: row.method, host: row.host, error: row.error)
            let texts = [diagnosis.headline] + diagnosis.steps.map(\.text) + diagnosis.segments.map(\.title)
            for text in texts {
                for word in banned where !(word == "Host Service" && text.contains(buttonName)) {
                    #expect(!text.contains(word), "\(row.name):\(text)")
                }
            }
        }
    }
}
