import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 安裝主機服務的共用步驟(#1581):三個系統 × 每種連線方式的指令與步驟。期望值是主機端 README 的字面指令。
@Suite("安裝主機服務的步驟")
struct HostServiceInstallGuideTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var system: HostOperatingSystem
        var connection: HostConfiguration.ConnectionMethod
        var command: String
        /// 在哪裡開終端機。
        var opens: String
        /// 選單按哪個鍵。
        var key: String
        var testDescription: String { "\(system) \(connection)" }
    }

    static let posix = "curl -fsSL https://github.com/raychiutw/purrdr.host/releases/latest/download/install.sh | sh"
    static let windows = "irm https://github.com/raychiutw/purrdr.host/releases/latest/download/install.ps1 | iex"

    static let cases: [Case] = [HostConfiguration.ConnectionMethod.relay, .https, .tailscaleSSH, .openSSH].flatMap { connection in
        [
            Case(system: .macOS, connection: connection, command: posix, opens: "Command-Space", key: "press Return"),
            Case(system: .linux, connection: connection, command: posix, opens: "open Terminal", key: "press Enter"),
            Case(system: .windows, connection: connection, command: windows, opens: "PowerShell", key: "press Enter"),
        ]
    }

    static func flattened(_ steps: [AddHostGuideInstruction]) -> [AddHostGuideInstruction] {
        steps.flatMap { [$0] + flattened($0.details) }
    }

    @Test("開終端機 → 貼上指令 → 選單按鍵 → 下一步;收合的進階設定在最後", arguments: cases)
    func steps(_ expected: Case) throws {
        let steps = HostServiceInstallGuide.steps(for: expected.system, connection: expected.connection)
        try #require(steps.count == 5)
        #expect(try steps.element(at: 0).text.contains(expected.opens))
        #expect(try steps.element(at: 0).command == nil)
        #expect(try steps.element(at: 1).command == expected.command)
        #expect(try steps.element(at: 1).text.contains(expected.key))
        #expect(try steps.element(at: 2).text.contains(expected.key))
        switch expected.connection {
        case .relay, .https:
            #expect(try steps.element(at: 3).text.contains("new one"), "purrdr 指令要新開的視窗才能用")
        case .tailscaleSSH, .openSSH:
            #expect(try steps.element(at: 3).text.contains("Try Again"), "SSH 由 app 代裝,手動裝好回來再試一次")
        }
        #expect(steps.dropLast().allSatisfy { $0.details.isEmpty })
        #expect(try !steps.element(at: 4).details.isEmpty)
        #expect(steps.compactMap(\.command) == [expected.command])
    }

    @Test("配對指令帶 --wait,並請使用者讓那個畫面開著")
    func pairCommandWaits() {
        #expect(HostServiceCommand.userPair == "purrdr pair --wait")
        let steps = HostServiceInstallGuide.pairingSteps(for: .macOS)
        let command = steps.firstIndex { $0.command == HostServiceCommand.userPair }
        #expect(command.map { steps.indices.contains($0 + 1) && steps[$0 + 1].text.contains("Leave that screen open") } == true)
    }

    @Test("給 Windows 貼的指令一律只含 ASCII(含進階設定與配對)")
    func windowsCommandsAreASCII() {
        for connection in [HostConfiguration.ConnectionMethod.relay, .https, .tailscaleSSH, .openSSH] {
            let all = Self.flattened(
                HostServiceInstallGuide.steps(for: .windows, connection: connection) + HostServiceInstallGuide.pairingSteps(for: .windows))
            let commands = all.compactMap(\.command)
            #expect(!commands.isEmpty)
            #expect(commands.allSatisfy { $0.allSatisfy(\.isASCII) }, "\(commands)")
        }
    }

    @Test("安裝不再寫 Tailscale 與 HTTPS 埠:沒有 --https-port,也沒有 Tailscale 字樣", arguments: cases)
    func installDoesNotMentionTailscale(_ expected: Case) {
        let all = Self.flattened(HostServiceInstallGuide.steps(for: expected.system, connection: expected.connection))
        for instruction in all {
            #expect(!instruction.text.contains("Tailscale"), "\(instruction.text)")
            #expect(instruction.command?.contains("https-port") != true)
            #expect(instruction.command?.contains("HTTPS_PORT") != true)
        }
    }

    @Test("HTTPS 配對:先 purrdr tailscale set(會問一次,打 y),再 purrdr pair", arguments: [HostOperatingSystem.macOS, .linux, .windows])
    func pairing(_ system: HostOperatingSystem) {
        let steps = HostServiceInstallGuide.pairingSteps(for: system)
        // Linux 上的 tailscale serve 要先讓自己的帳號能改設定(主機端 tailscale/error.rs 的提示)。
        let operatorStep = system == .linux ? ["sudo tailscale set --operator=$USER"] : []
        #expect(steps.compactMap(\.command) == operatorStep + ["purrdr tailscale set", "purrdr pair --wait"])
        #expect(steps.contains { $0.text.contains("Type y") })
    }

    @Test("知道位址時由位址種類決定;還沒有位址時看選的方式", arguments: [
        ("", HostPairingRoute.tailscale, ["purrdr tailscale set", "purrdr pair --wait"]),
        ("", .ownAddress, []),
        ("studio.tail1234.ts.net", .ownAddress, ["purrdr tailscale set", "purrdr pair --wait"]),
        ("studio-mac", .tailscale, ["purrdr tailscale set", "purrdr pair --wait"]),
        ("studio-mac", .ownAddress, ["purrdr https set studio-mac:47821 --listen-port 47821", "purrdr pair --wait"]),
        ("192.168.1.20", .ownAddress, ["purrdr https set 192.168.1.20:47821 --listen-port 47821", "purrdr pair --wait"]),
        ("192.168.1.20", .tailscale, ["purrdr https set 192.168.1.20:47821 --listen-port 47821", "purrdr pair --wait"]),
        ("studio.local", .ownAddress, ["purrdr https set studio.local:47821 --listen-port 47821", "purrdr pair --wait"]),
        ("203.0.113.5", .tailscale, ["purrdr https set 203.0.113.5:47821 --listen-port 47821", "purrdr pair --wait"]),
    ])
    func oneRule(typed: String, route: HostPairingRoute, commands: [String]) {
        let address = typed.isEmpty ? nil : HostServiceAddress(host: typed, port: 47821)
        let steps = HostServiceInstallGuide.pairingSteps(for: .macOS, address: address, loaded: nil, route: route)
        #expect(steps.compactMap(\.command) == commands)
        #expect(!steps.contains { $0.text.contains("Skip them") })
    }

    @Test("手打的家裡位址:要允許連入,不提路由器與關 Wi-Fi;掃到或存著的同一個位址只顯示 QR code", arguments: [
        "192.168.1.20", "studio.local", "studio-mac", "[fd00::1]",
    ])
    func typedHomeAddress(host: String) throws {
        let address = try #require(HostServiceAddress(host: host, port: 9000))
        let steps = HostServiceInstallGuide.pairingSteps(for: .macOS, address: address, loaded: nil, route: .ownAddress)
        let target = host.hasPrefix("[") ? "'\(host):9000'" : "\(host):9000"
        #expect(steps.compactMap(\.command) == ["purrdr https set \(target) --listen-port 9000", "purrdr pair --wait"])
        #expect(steps.contains { $0.text.contains("allow incoming") })
        #expect(!steps.contains { $0.text.contains("router") || $0.text.contains("Wi-Fi") })
        let known = HostServiceInstallGuide.pairingSteps(for: .macOS, address: address, loaded: address, route: .ownAddress)
        #expect(known.compactMap(\.command) == ["purrdr pair --wait"])
    }

    @Test("進階設定的帶選項寫法:三個系統各自可拷貝")
    func advancedOptionForms() {
        let unix = Self.flattened(HostServiceInstallGuide.steps(for: .linux, connection: .https)).compactMap(\.command)
        #expect(unix.contains("\(Self.posix) -s -- --session work"))
        for option in ["--session <name>", "--auto-update", "--no-auto-update", "--path", "--no-path"] { #expect(unix.contains(option)) }
        let windows = Self.flattened(HostServiceInstallGuide.steps(for: .windows, connection: .https)).compactMap(\.command)
        let script = "https://github.com/raychiutw/purrdr.host/releases/latest/download/install.ps1"
        #expect(windows.contains("& ([scriptblock]::Create((irm \(script)))) --session work"))
        #expect(windows.contains("$env:PURRDR_SESSION='work'; irm \(script) | iex"))
    }

    @Test("進階區不放 --json、--yes、--port(本機埠)", arguments: cases)
    func advancedHidesScriptingOptions(_ expected: Case) {
        for instruction in Self.flattened(HostServiceInstallGuide.steps(for: expected.system, connection: expected.connection)) {
            let shown = instruction.text + " " + (instruction.command ?? "")
            for hidden in ["--json", "--yes", "--port"] {
                #expect(!shown.contains(hidden), "不該出現「\(hidden)」:\(shown)")
            }
        }
    }

    @Test("說明文字只講用途:不夾選項或環境變數(寫法放在可拷貝的指令裡)", arguments: cases)
    func textHasNoFlags(_ expected: Case) {
        let all = Self.flattened(HostServiceInstallGuide.steps(for: expected.system, connection: expected.connection))
            + HostServiceInstallGuide.pairingSteps(for: expected.system)
        for instruction in all {
            #expect(!instruction.text.contains("--"), "說明夾了選項:\(instruction.text)")
            #expect(!instruction.text.contains("-s "), "說明夾了選項:\(instruction.text)")
            #expect(!instruction.text.contains("PURRDR_"), "說明夾了環境變數:\(instruction.text)")
        }
    }

    @Test("進階區附官網完整安裝選項連結", arguments: cases)
    func advancedLinksToTheWebsite(_ expected: Case) {
        let links = Self.flattened(HostServiceInstallGuide.steps(for: expected.system, connection: expected.connection)).compactMap(\.link)
        #expect(links == [URL(string: "https://raychiutw.github.io/purrdr/host-service/#install-options")!])
    }
}
