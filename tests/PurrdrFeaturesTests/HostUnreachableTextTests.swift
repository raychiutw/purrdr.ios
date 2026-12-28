import PurrdrCore
import PurrdrSSH
import Testing
@testable import PurrdrAgentFeatures

/// 連不上主機的主說明(#1627):只有經 Tailscale 連線時才請人開 Tailscale;一般 SSH 或不知道連線方式時,用都適用的說法。
@Suite("連不上主機的說明與連線方式一致")
struct HostUnreachableTextTests {
    struct Row: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var error: SSHConnectionError
        var tailscale: String
        var other: String
    }

    static let rows = [
        Row(testDescription: "找不到主機", error: .hostNotFound,
            tailscale: "Couldn’t find this host. Check the address, and that Tailscale is on for this device.",
            other: "Couldn’t find this host. Check the address, and that this device is on a network that can reach it."),
        Row(testDescription: "逾時", error: .timedOut,
            tailscale: "The host didn’t answer in time. Make sure it’s awake and Tailscale is on for both devices.",
            other: "The host didn’t answer in time. Make sure it’s awake and this device is on a network that can reach it."),
        Row(testDescription: "連不上", error: .unreachable,
            tailscale: "Couldn’t reach this host. Make sure Tailscale is on for both devices.",
            other: "Couldn’t reach this host. Make sure it’s awake and this device is on a network that can reach it."),
    ]

    @Test("Tailscale SSH 請人開 Tailscale;一般 SSH 與不知道時不提", arguments: rows)
    func textFollowsConnection(_ row: Row) {
        #expect(HostErrorText.message(for: row.error, connection: .tailscaleSSH) == row.tailscale)
        #expect(HostErrorText.message(for: row.error, connection: .openSSH, authentication: .password) == row.other)
        #expect(HostErrorText.message(for: row.error) == row.other)
    }

    @Test("拒絕連線:只有 Tailscale SSH 提 Tailscale")
    func refusedFollowsConnection() {
        let error = SSHConnectionError.connectionRefused
        #expect(HostErrorText.message(for: error, connection: .tailscaleSSH).contains("Tailscale"))
        #expect(HostErrorText.message(for: error, connection: .openSSH, authentication: .password) == "The host refused the connection. Check that Remote Login is on.")
        #expect(HostErrorText.message(for: error) == "The host refused the connection. Make sure it accepts remote connections.")
    }

    @Test("一般 SSH 連到 Tailscale 位址時,步驟才請人開 Tailscale")
    func openSSHStepsFollowAddress() {
        func steps(_ host: String) -> [String] {
            ConnectionDiagnosis(method: .openSSH, host: host, error: SSHConnectionError.timedOut).steps.map(\.text)
        }
        #expect(steps("100.100.1.2").contains("Turn on Tailscale on this iPhone."))
        #expect(!steps("192.168.1.20").contains { $0.contains("Tailscale") })
    }
}
