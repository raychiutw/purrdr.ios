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

    private static let fingerprintA = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
    private static let fingerprintB = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
    private static let cannotReach = "Can’t reach the host"
    private static let tailscaleCommands = ["tailscale status"]

    private static let rows: [Row] = [
        Row(name: "Tailscale SSH 找不到主機", method: .tailscaleSSH, error: SSHConnectionError.hostNotFound, failed: .network, headline: cannotReach, commands: tailscaleCommands),
        Row(name: "Tailscale SSH 逾時", method: .tailscaleSSH, error: SSHConnectionError.timedOut, failed: .network, headline: cannotReach, commands: tailscaleCommands),
        Row(name: "OpenSSH 逾時不提 Tailscale", method: .openSSH, error: SSHConnectionError.timedOut, failed: .network, headline: cannotReach, commands: []),
        Row(name: "Tailscale SSH 被拒絕", method: .tailscaleSSH, error: SSHConnectionError.connectionRefused, failed: .network, headline: "The host isn’t accepting connections", commands: []),
        Row(name: "OpenSSH 被拒絕不指向登入", method: .openSSH, error: SSHConnectionError.connectionRefused, failed: .network, headline: "The host isn’t accepting connections", commands: []),
        Row(name: "OpenSSH 認證失敗", method: .openSSH, error: SSHConnectionError.authenticationFailed, failed: .signIn, headline: "The host didn’t let you in", commands: []),
        Row(name: "SSH 中途斷線", method: .tailscaleSSH, error: SSHConnectionError.connectionLost, failed: .network, headline: "The connection dropped", commands: tailscaleCommands),
        Row(name: "SSH 主機服務沒裝", method: .openSSH, error: HostServiceBridgeError.notInstalled, failed: .purrdr, headline: "Purrdr isn’t installed on the host", commands: []),
        Row(name: "SSH 主機服務太舊", method: .tailscaleSSH, error: HostServiceBridgeError.updateRequired, failed: .purrdr, headline: "Purrdr on the host is out of date", commands: ["purrdr-host-service update"]),
        Row(name: "SSH 橋接其他失敗", method: .tailscaleSSH, error: HostServiceBridgeError.failed(exitCode: 9, message: "x"), failed: .purrdr, headline: "Purrdr on the host isn’t answering", commands: ["purrdr status"]),
        Row(name: "SSH herdr 沒在跑", method: .tailscaleSSH, error: HostProbeError.serverNotRunning, failed: .agents, headline: "The host isn’t started yet", commands: []),
        Row(name: "HTTPS Tailscale 沒開", method: .https, error: HostServiceError.notOnTailnet, failed: .network, headline: cannotReach, commands: tailscaleCommands),
        Row(name: "HTTPS 位址沒回應", method: .https, error: HostServiceError.unreachable, failed: .link, headline: "The host didn’t answer", commands: ["purrdr status"]),
        Row(name: "HTTPS 不是 Purrdr", method: .https, error: HostServiceError.notHostService, failed: .link, headline: "The host didn’t answer", commands: ["purrdr status"]),
        Row(name: "HTTPS 中途斷線保守歸網路,不指向位址", method: .https, error: HostServiceError.connectionLost, failed: .network, headline: "The connection dropped", commands: tailscaleCommands),
        Row(name: "HTTPS 主機服務沒在執行", method: .https, error: HostServiceError.hostServiceNotRunning, failed: .purrdr, headline: "Purrdr isn’t running on the host", commands: ["purrdr status"]),
        Row(name: "HTTPS 配對碼打錯", method: .https, error: HostServiceError.pairingCodeInvalid, failed: .link, headline: "This pairing code doesn’t work, or nobody can approve this device yet", commands: ["purrdr pair --wait"]),
        Row(name: "HTTPS 配對碼過期", method: .https, error: HostServiceError.pairingCodeExpired, failed: .link, headline: "This pairing code expired", commands: ["purrdr pair --wait"]),
        Row(name: "HTTPS 配對時主機服務太舊", method: .https, error: HostPairingError.hostServiceOutdated, failed: .purrdr, headline: "Purrdr on the host is out of date", commands: ["purrdr-host-service update", "purrdr pair --wait"]),
        Row(name: "HTTPS 配對中途停下", method: .https, error: HostPairingError.stopped, failed: .link, headline: "Pairing stopped", commands: ["purrdr pair --wait"]),
        Row(name: "HTTPS 配對等太久", method: .https, error: HostPairingError.timedOut, failed: .link, headline: "The host didn’t finish pairing in time", commands: ["purrdr pair --wait"]),
        Row(name: "HTTPS 位址不能配對", method: .https, error: HostPairingError.addressNotSupported, failed: .link, headline: "What you entered can’t be used to pair", commands: ["purrdr pair --wait"]),
        Row(name: "HTTPS 還沒配對", method: .https, error: HostServiceError.notPaired, failed: .link, headline: "This device isn’t connected to the host", commands: []),
        Row(name: "HTTPS 權杖失效", method: .https, error: HostServiceError.deviceTokenInvalid, failed: .link, headline: "The host doesn’t recognize this device", commands: []),
        Row(name: "HTTPS 權杖已撤銷", method: .https, error: HostServiceError.deviceTokenRevoked, failed: .link, headline: "This device was removed from the host", commands: []),
        Row(name: "HTTPS 等待核准", method: .https, error: HostServiceError.devicePendingApproval, failed: .link, headline: "This device is waiting for approval", commands: []),
        Row(name: "HTTPS 唯讀裝置", method: .https, error: HostServiceError.readOnlyDevice, failed: .link, headline: "This device can only view", commands: []),
        Row(name: "HTTPS 協定版本不符", method: .https, error: HostServiceError.protocolVersionUnsupported(supported: [1]), failed: .purrdr, headline: "Purrdr and the host don’t match", commands: []),
        Row(name: "HTTPS 主機身分驗不過", method: .https, error: HostServiceError.hostIdentityInvalid, failed: .link, headline: "This host couldn’t prove who it is", commands: []),
        Row(name: "HTTPS 主機身分改變", method: .https, error: HostServiceError.hostIdentityChanged(presented: fingerprintA, pinned: fingerprintB), failed: .link, headline: "This host doesn’t look like the one you added", commands: []),
        Row(name: "HTTPS 主機沒出示身分", method: .https, error: HostServiceError.hostIdentityMissing(pinned: fingerprintB), failed: .link, headline: "This host didn’t show who it is", commands: []),
        Row(name: "SSH 橋接的權杖失效走登入段", method: .tailscaleSSH, error: HostServiceError.deviceTokenInvalid, failed: .signIn, headline: "The host doesn’t recognize this device", commands: []),
        Row(name: "中繼的配對碼打錯走中繼段", method: .relay, error: HostServiceError.pairingCodeInvalid, failed: .relay, headline: "This pairing code doesn’t work, or nobody can approve this device yet", commands: ["purrdr pair --wait"]),
        Row(name: "HTTPS herdr 判斷不了", method: .https, error: HostServiceError.herdrUnavailable(.undetermined), failed: .agents, headline: "The host isn’t ready yet", commands: []),
        Row(name: "HTTPS herdr 沒裝", method: .https, error: HostServiceError.herdrUnavailable(.notInstalled), failed: .agents, headline: "The host isn’t set up yet", commands: []),
        Row(name: "中繼 herdr 沒啟動", method: .relay, error: HostServiceError.herdrUnavailable(.notRunning), failed: .agents, headline: "The host isn’t started yet", commands: []),
        Row(name: "沒有連線方式", method: nil, error: SSHConnectionError.timedOut, failed: .network, headline: cannotReach, commands: tailscaleCommands),
    ]

    @Test("中繼升級被拒(例如 404):指到中繼服務這一段,進階資訊帶著狀態碼")
    func relayUpgradeRejectedShowsTheStatusCode() throws {
        let diagnosis = ConnectionDiagnosis(method: .relay, error: RelayConnectionError.upgradeRejected(status: 404))

        #expect(diagnosis.failedSegment?.kind == .relay)
        #expect(try #require(diagnosis.rawReason).contains("404"))
    }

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

    @Test("配對、權杖與身分錯誤不說成「沒回應」,每種都有自己的說法")
    func identityErrorsAreNeverNotAnswering() {
        let errors: [HostServiceError] = [
            .pairingCodeInvalid, .pairingCodeExpired, .notPaired, .deviceTokenInvalid, .deviceTokenRevoked, .devicePendingApproval,
            .readOnlyDevice, .protocolVersionUnsupported(supported: [1]), .hostIdentityInvalid,
            .hostIdentityChanged(presented: Self.fingerprintA, pinned: Self.fingerprintB), .hostIdentityMissing(pinned: Self.fingerprintB),
        ]
        let notAnswering = String(localized: "Purrdr on the host isn’t answering")
        var headlines: Set<String> = []
        for method in [HostConfiguration.ConnectionMethod.https, .tailscaleSSH, .openSSH, .relay] {
            for error in errors {
                let diagnosis = ConnectionDiagnosis(method: method, error: error)
                #expect(diagnosis.headline != notAnswering, "\(method) \(error)")
                #expect(diagnosis.failedSegment != nil, "\(method) \(error)")
                if method == .https { headlines.insert(diagnosis.headline) }
            }
        }
        #expect(headlines.count == errors.count, "每種錯誤的 headline 不重複")
    }

    @Test("其他主機服務錯誤仍是 Purrdr 沒回應(不誤改)")
    func otherHostServiceErrorsStayNotAnswering() {
        let diagnosis = ConnectionDiagnosis(method: .https, error: HostServiceError.unexpectedResponse)
        #expect(diagnosis.headline == "Purrdr on the host isn’t answering")
    }

    @Test("診斷與錯誤說明的英文文字稱主機為 host,不稱 computer")
    func englishSaysHostNotComputer() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["ConnectionDiagnosis.swift", "HostErrorText.swift"] {
            let url = root.appendingPathComponent("src/PurrdrAgentFeatures/\(name)")
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//"), code.localizedCaseInsensitiveContains("computer") else { continue }
                // 例外:匯入私鑰說明裡的「your computer」是使用者自己的電腦,不是主機。
                #expect(code.contains("On your computer, run this"), "\(name):\(index + 1) 英文請說 host:\(code)")
            }
        }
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
            #expect(diagnosis.headline == String(localized: "Purrdr isn’t running on the host"))
            #expect(diagnosis.steps.compactMap(\.command) == ["purrdr status"])
        }
        // HTTPS 直連的 502 是同一個錯誤(`URLSessionHostServiceTransport` 把 502 換成它)。
        let https = ConnectionDiagnosis(method: .https, error: HostServiceError.hostServiceNotRunning)
        #expect(https.headline == String(localized: "Purrdr isn’t running on the host"))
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
        let sameNetwork = String(localized: "Make sure this iPhone is on the same network as the host.")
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

    @Test("HTTPS 依位址說明(#1629):同一個網路的不提 Tailscale,對外位址提路由器,Tailscale 位址照舊", arguments: [
        HostServiceError.unreachable, .hostNotFound, .notOnTailnet, .connectionLost,
    ])
    func httpsStepsFollowTheAddress(error: HostServiceError) {
        let sameNetwork = String(localized: "Make sure this iPhone is on the same network as the host.")
        for host in ["192.168.1.20", "10.0.0.5", "studio.local"] {
            let diagnosis = ConnectionDiagnosis(method: .https, host: host, error: error)
            #expect(diagnosis.failedSegment?.kind == .network, "\(host) \(error)")
            #expect(diagnosis.steps.contains { $0.text == sameNetwork }, "\(host) \(error)")
            #expect(!diagnosis.steps.contains { $0.text.contains("Tailscale") || $0.command?.contains("tailscale") == true }, "\(host) \(error)")
        }
        guard error != .unreachable else { return }
        let outside = ConnectionDiagnosis(method: .https, host: "home.example.com", error: error)
        #expect(!outside.steps.contains { $0.text.contains("Tailscale") })
        let tailscale = ConnectionDiagnosis(method: .https, host: "studio.tail1234.ts.net", error: error)
        #expect(tailscale.steps.contains { $0.command == "tailscale status" })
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
